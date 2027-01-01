import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:campus_vault/features/pdf_tools/pdf_image_compressor.dart';
import 'package:campus_vault/features/pdf_tools/pdf_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart' as pdf_lib;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

/// Builds a deterministic photographic-like image with smooth gradients and
/// fine noise so high-quality JPEG encoding produces realistic ~300-500 KB
/// payloads that compress sharply at lower quality.
img.Image _makePhoto(int w, int h, {int seed = 42, bool grayscale = false}) {
  final rng = math.Random(seed);
  final image = img.Image(width: w, height: h, numChannels: 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final n = rng.nextInt(40) - 20;
      if (grayscale) {
        final v =
            (128 + 80 * math.sin(x / 18) * math.cos(y / 22) + n).round().clamp(
              0,
              255,
            );
        image.setPixelRgb(x, y, v, v, v);
      } else {
        final r = ((x * 255 ~/ w) + 40 * math.sin(y / 14) + n).round().clamp(
          0,
          255,
        );
        final g = ((y * 255 ~/ h) + 40 * math.cos(x / 17) + n).round().clamp(
          0,
          255,
        );
        final b =
            (((x + y) * 255 ~/ (w + h)) + 40 * math.sin((x - y) / 15) + n)
                .round()
                .clamp(0, 255);
        image.setPixelRgb(x, y, r, g, b);
      }
    }
  }
  return image;
}

/// Builds a minimal single-page PDF containing one image XObject with arbitrary
/// stream dictionary entries and raw bytes (exact control over /Filter,
/// /ColorSpace, /SMask, /Matte, etc.).
Uint8List _buildRawImagePdf({
  required Uint8List imageBytes,
  required int width,
  required int height,
  required String colorSpaceEntry,
  required String filterEntry,
  String extraDict = '',
  List<String> extraObjects = const [],
  String pageText = 'Sample caption',
}) {
  final objects = <String>[
    '1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n',
    '2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n',
    '3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] '
        '/Resources << /XObject << /Im0 5 0 R >> /Font << /F1 6 0 R >> >> '
        '/Contents 4 0 R >>\nendobj\n',
    '', // 4: content stream
    '', // 5: image stream
    '6 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n',
    ...extraObjects,
  ];
  final content =
      'q 500 0 0 600 40 180 cm /Im0 Do Q BT /F1 14 Tf 40 100 Td ($pageText) Tj ET';
  final contentBytes = Uint8List.fromList(content.codeUnits);
  final out = BytesBuilder();
  out.add('%PDF-1.4\n%\xFF\xFF\xFF\xFF\n'.codeUnits);
  final offsets = <int>[0];

  void writeObj(List<int> bytes) {
    offsets.add(out.length);
    out.add(bytes);
  }

  for (var i = 0; i < objects.length; i++) {
    final objNum = i + 1;
    if (objNum == 4) {
      final header =
          '4 0 obj\n<< /Length ${contentBytes.length} >>\nstream\n';
      writeObj([...header.codeUnits, ...contentBytes, ...'\nendstream\nendobj\n'.codeUnits]);
    } else if (objNum == 5) {
      final header =
          '5 0 obj\n<< /Type /XObject /Subtype /Image '
          '/Width $width /Height $height '
          '/BitsPerComponent 8 '
          '/ColorSpace $colorSpaceEntry '
          '$filterEntry '
          '$extraDict '
          '/Length ${imageBytes.length} >>\nstream\n';
      writeObj([...header.codeUnits, ...imageBytes, ...'\nendstream\nendobj\n'.codeUnits]);
    } else {
      writeObj(objects[i].codeUnits);
    }
  }

  final xrefOffset = out.length;
  out.add('xref\n0 ${offsets.length}\n'.codeUnits);
  out.add('0000000000 65535 f \n'.codeUnits);
  for (var i = 1; i < offsets.length; i++) {
    out.add('${offsets[i].toString().padLeft(10, '0')} 00000 n \n'.codeUnits);
  }
  out.add(
    'trailer\n<< /Size ${offsets.length} /Root 1 0 R >>\n'
            'startxref\n$xrefOffset\n%%EOF\n'
        .codeUnits,
  );
  return out.toBytes();
}

/// Inserts an EXIF Orientation tag (APP1) right after JPEG SOI (0xFFD8).
Uint8List _injectExifOrientation(Uint8List jpeg, int orientation) {
  final tiff = ByteData(26)
    // Little-endian 'II', magic 42, IFD0 offset 8
    ..setUint8(0, 0x49)
    ..setUint8(1, 0x49)
    ..setUint16(2, 42, Endian.little)
    ..setUint32(4, 8, Endian.little)
    // 1 directory entry
    ..setUint16(8, 1, Endian.little)
    // Tag 0x0112 (Orientation), type SHORT (3), count 1, value = orientation
    ..setUint16(10, 0x0112, Endian.little)
    ..setUint16(12, 3, Endian.little)
    ..setUint32(14, 1, Endian.little)
    ..setUint16(18, orientation, Endian.little)
    // Next IFD offset 0
    ..setUint32(22, 0, Endian.little);
  final exifHeader = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00]; // Exif\0\0
  final payloadLen = 2 + exifHeader.length + tiff.lengthInBytes;
  return Uint8List.fromList([
    jpeg[0],
    jpeg[1],
    0xFF,
    0xE1,
    (payloadLen >> 8) & 0xFF,
    payloadLen & 0xFF,
    ...exifHeader,
    ...tiff.buffer.asUint8List(),
    ...jpeg.sublist(2),
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('pdf_compress_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => temp.path,
        );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await temp.delete(recursive: true);
  });

  String extractText(Uint8List bytes, {String? password}) {
    final doc = sf.PdfDocument(inputBytes: bytes, password: password);
    try {
      return sf.PdfTextExtractor(doc).extractText();
    } finally {
      doc.dispose();
    }
  }

  test('compresses JPEG-only PDF dramatically at 20% quality and preserves text', () async {
    final photo = _makePhoto(1200, 1600);
    final highJpeg = img.encodeJpg(photo, quality: 95);
    final pdfDoc = pw.Document();
    pdfDoc.addPage(
      pw.Page(
        pageFormat: pdf_lib.PdfPageFormat.a4,
        build: (_) => pw.Column(
          children: [
            pw.Text('Important JPEG Report'),
            pw.Expanded(child: pw.Image(pw.MemoryImage(highJpeg))),
          ],
        ),
      ),
    );
    final source = File('${temp.path}/jpeg_report.pdf');
    await source.writeAsBytes(await pdfDoc.save());
    final before = await source.length();
    expect(before, greaterThan(200 * 1024));

    final out = await PdfService.instance.compress(source, imageQuality: 20);
    final afterBytes = await out.readAsBytes();
    final after = afterBytes.length;

    expect(after, lessThan(before * 0.45));
    expect(
      extractText(afterBytes).replaceAll(RegExp(r'\s+'), ' '),
      contains('Important JPEG Report'),
    );
    expect(await PdfService.instance.pageCount(out), 1);
  });

  test('downscales oversized images at low quality and preserves size at high quality', () async {
    final big = _makePhoto(2400, 1800);
    final highJpeg = img.encodeJpg(big, quality: 92);
    final pdfBytes = _buildRawImagePdf(
      imageBytes: highJpeg,
      width: 2400,
      height: 1800,
      colorSpaceEntry: '/DeviceRGB',
      filterEntry: '/Filter /DCTDecode',
    );

    final lowRes = recompressPdfImages(pdfBytes, quality: 20);
    expect(lowRes.imagesOptimized, 1);
    expect(lowRes.bytes.length, lessThan(pdfBytes.length * 0.25));
    expect(String.fromCharCodes(lowRes.bytes), contains('/Width 1600'));
    expect(String.fromCharCodes(lowRes.bytes), contains('/Height 1200'));

    final highRes = recompressPdfImages(pdfBytes, quality: 85);
    expect(highRes.imagesOptimized, 1);
    expect(String.fromCharCodes(highRes.bytes), contains('/Width 2400'));
    expect(String.fromCharCodes(highRes.bytes), contains('/Height 1800'));
  });

  test('compresses DeviceGray, ICCBased, and Indexed image PDFs', () async {
    // 1. DeviceGray FlateDecode
    final gray = _makePhoto(512, 512, grayscale: true);
    final grayPixels = Uint8List.fromList([
      for (var y = 0; y < 512; y++)
        for (var x = 0; x < 512; x++) gray.getPixel(x, y).r.toInt(),
    ]);
    final grayFlate = Uint8List.fromList(zlib.encode(grayPixels));
    final grayPdf = _buildRawImagePdf(
      imageBytes: grayFlate,
      width: 512,
      height: 512,
      colorSpaceEntry: '/DeviceGray',
      filterEntry: '/Filter /FlateDecode',
    );
    final grayRes = recompressPdfImages(grayPdf, quality: 20);
    expect(grayRes.imagesOptimized, 1);
    expect(grayRes.bytes.length, lessThan(grayPdf.length * 0.5));
    expect(extractText(grayRes.bytes), contains('Sample caption'));

    // 2. ICCBased (3-component) JPEG
    final rgbJpeg = img.encodeJpg(_makePhoto(800, 600), quality: 95);
    final dummyIcc = Uint8List.fromList([0, 0, 0, 12]);
    final iccPdf = _buildRawImagePdf(
      imageBytes: rgbJpeg,
      width: 800,
      height: 600,
      colorSpaceEntry: '[/ICCBased 7 0 R]',
      filterEntry: '/Filter /DCTDecode',
      extraObjects: [
        '7 0 obj\n<< /N 3 /Length ${dummyIcc.length} >>\nstream\n'
            '${String.fromCharCodes(dummyIcc)}\nendstream\nendobj\n',
      ],
    );
    final iccRes = recompressPdfImages(iccPdf, quality: 20);
    expect(iccRes.imagesOptimized, 1);
    expect(iccRes.bytes.length, lessThan(iccPdf.length * 0.4));

    // 3. Indexed FlateDecode
    final palette = Uint8List(256 * 3);
    for (var i = 0; i < 256; i++) {
      palette[i * 3] = i;
      palette[i * 3 + 1] = (255 - i);
      palette[i * 3 + 2] = (i * 3) & 0xFF;
    }
    final rng = math.Random(7);
    final indices = Uint8List.fromList(
      List.generate(512 * 512, (i) => ((i ~/ 512 + i % 512) + rng.nextInt(30)) & 0xFF),
    );
    final idxFlate = Uint8List.fromList(zlib.encode(indices));
    final palHex = palette.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final idxPdf = _buildRawImagePdf(
      imageBytes: idxFlate,
      width: 512,
      height: 512,
      colorSpaceEntry: '[/Indexed /DeviceRGB 255 <$palHex>]',
      filterEntry: '/Filter /FlateDecode',
    );
    final idxRes = recompressPdfImages(idxPdf, quality: 20);
    expect(idxRes.imagesOptimized, 1);
    expect(idxRes.bytes.length, lessThan(idxPdf.length * 0.5));
  });

  test('preserves SMask objects and skips base images with Matte SMask', () {
    final rgbJpeg = img.encodeJpg(_makePhoto(512, 512), quality: 95);
    final maskRaw = Uint8List.fromList(zlib.encode(Uint8List(512 * 512)..fillRange(0, 512 * 512, 200)));

    final withSmask = _buildRawImagePdf(
      imageBytes: rgbJpeg,
      width: 512,
      height: 512,
      colorSpaceEntry: '/DeviceRGB',
      filterEntry: '/Filter /DCTDecode',
      extraDict: '/SMask 7 0 R',
      extraObjects: [
        '7 0 obj\n<< /Type /XObject /Subtype /Image /Width 512 /Height 512 '
            '/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode '
            '/Length ${maskRaw.length} >>\nstream\n'
            '${String.fromCharCodes(maskRaw)}\nendstream\nendobj\n',
      ],
    );
    final smaskRes = recompressPdfImages(withSmask, quality: 20);
    // Only the base image should be recompressed; the /SMask itself stays untouched.
    expect(smaskRes.imagesOptimized, 1);
    expect(smaskRes.bytes.length, lessThan(withSmask.length * 0.5));

    final withMatte = _buildRawImagePdf(
      imageBytes: rgbJpeg,
      width: 512,
      height: 512,
      colorSpaceEntry: '/DeviceRGB',
      filterEntry: '/Filter /DCTDecode',
      extraDict: '/SMask 7 0 R',
      extraObjects: [
        '7 0 obj\n<< /Type /XObject /Subtype /Image /Width 512 /Height 512 '
            '/ColorSpace /DeviceGray /BitsPerComponent 8 /Matte [1 1 1] '
            '/Filter /FlateDecode /Length ${maskRaw.length} >>\nstream\n'
            '${String.fromCharCodes(maskRaw)}\nendstream\nendobj\n',
      ],
    );
    final matteRes = recompressPdfImages(withMatte, quality: 20);
    expect(matteRes.imagesOptimized, 0);
  });

  test('undoes EXIF orientation so embedded JPEGs are never double-rotated', () async {
    // 200x100 landscape image: left half pure red, right half pure blue.
    final canvas = img.Image(width: 200, height: 100, numChannels: 3);
    for (var y = 0; y < 100; y++) {
      for (var x = 0; x < 200; x++) {
        if (x < 100) {
          canvas.setPixelRgb(x, y, 240, 20, 20);
        } else {
          canvas.setPixelRgb(x, y, 20, 20, 240);
        }
      }
    }
    // Add slight variation so q=20 is smaller than q=98.
    final rng = math.Random(1);
    for (var y = 0; y < 100; y += 2) {
      for (var x = 0; x < 200; x += 2) {
        final p = canvas.getPixel(x, y);
        final d = rng.nextInt(18) - 9;
        canvas.setPixelRgb(
          x,
          y,
          (p.r.toInt() + d).clamp(0, 255),
          (p.g.toInt() + d).clamp(0, 255),
          (p.b.toInt() + d).clamp(0, 255),
        );
      }
    }
    final exifJpeg = _injectExifOrientation(
      img.encodeJpg(canvas, quality: 98),
      6,
    );
    final pdfBytes = _buildRawImagePdf(
      imageBytes: exifJpeg,
      width: 200,
      height: 100,
      colorSpaceEntry: '/DeviceRGB',
      filterEntry: '/Filter /DCTDecode',
    );
    final res = recompressPdfImages(pdfBytes, quality: 20);
    expect(res.imagesOptimized, 1);
    final outText = String.fromCharCodes(res.bytes);
    expect(outText, contains('/Width 200'));
    expect(outText, contains('/Height 100'));

    // Extract the embedded JPEG stream and verify red stays on left, blue on right.
    final soi = _findBytes(res.bytes, [0xFF, 0xD8, 0xFF]);
    expect(soi, greaterThan(0));
    final eoi = _findBytes(res.bytes, [0xFF, 0xD9], start: soi);
    expect(eoi, greaterThan(soi));
    final embedded = img.decodeJpg(res.bytes.sublist(soi, eoi + 2))!;
    expect(embedded.width, 200);
    expect(embedded.height, 100);
    final left = embedded.getPixel(25, 50);
    final right = embedded.getPixel(175, 50);
    expect(left.r, greaterThan(180));
    expect(left.b, lessThan(80));
    expect(right.b, greaterThan(180));
    expect(right.r, lessThan(80));
  });

  test('compresses password-protected JPEG PDF while keeping encryption intact', () async {
    final photo = _makePhoto(900, 1200);
    final highJpeg = img.encodeJpg(photo, quality: 95);
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: pdf_lib.PdfPageFormat.a4,
        build: (_) => pw.Column(
          children: [
            pw.Text('Secret Scan'),
            pw.Expanded(child: pw.Image(pw.MemoryImage(highJpeg))),
          ],
        ),
      ),
    );
    final plain = File('${temp.path}/plain.pdf');
    await plain.writeAsBytes(await doc.save());
    final encrypted = await PdfService.instance.encrypt(plain, 'pass123');
    final before = await encrypted.length();

    final compressed = await PdfService.instance.compress(
      encrypted,
      imageQuality: 20,
      password: 'pass123',
    );
    final after = await compressed.length();
    expect(after, lessThan(before * 0.45));

    await expectLater(
      PdfService.instance.pageCount(compressed),
      throwsA(isA<PdfPasswordRequired>()),
    );
    expect(await PdfService.instance.pageCount(compressed, password: 'pass123'), 1);
    expect(
      extractText(
        await compressed.readAsBytes(),
        password: 'pass123',
      ).replaceAll(RegExp(r'\s+'), ' '),
      contains('Secret Scan'),
    );
  });

  test('throws PdfPasswordRequired or PdfWrongPassword on encrypted PDF without valid password', () async {
    final doc = pw.Document();
    doc.addPage(pw.Page(build: (_) => pw.Text('Locked')));
    final plain = File('${temp.path}/locked_src.pdf');
    await plain.writeAsBytes(await doc.save());
    final encrypted = await PdfService.instance.encrypt(plain, 'pw');

    await expectLater(
      PdfService.instance.compress(encrypted),
      throwsA(isA<PdfPasswordRequired>()),
    );
    await expectLater(
      PdfService.instance.compress(encrypted, password: 'wrong'),
      throwsA(isA<PdfWrongPassword>()),
    );
  });
}

int _findBytes(Uint8List haystack, List<int> needle, {int start = 0}) {
  for (var i = start; i <= haystack.length - needle.length; i++) {
    var matched = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        matched = false;
        break;
      }
    }
    if (matched) return i;
  }
  return -1;
}
