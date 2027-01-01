import 'dart:io';
import 'dart:ui' as ui;

import 'package:campus_vault/features/pdf_tools/pdf_font_registry.dart';
import 'package:campus_vault/features/pdf_tools/pdf_service.dart';
import 'package:campus_vault/features/pdf_tools/tools/text_editor_screen.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_manipulator/io.dart';
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:printing/printing.dart';
import 'package:printing/src/interface.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

class _TestPicker extends FilePicker {
  _TestPicker(this.files);
  final List<PlatformFile> files;
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => FilePickerResult(files);
}

class _PopplerRaster extends PrintingPlatform {
  _PopplerRaster(this.temp);
  final Directory temp;
  var _seq = 0;

  @override
  Future<PrintingInfo> info() async => const PrintingInfo(canRaster: true);

  @override
  Stream<PdfRaster> raster(
    Uint8List document,
    List<int>? pages,
    double dpi,
  ) async* {
    final pdf = File('${temp.path}/r_${_seq++}.pdf');
    await pdf.writeAsBytes(document);
    for (final page in pages!) {
      final prefix = '${temp.path}/p_${_seq++}';
      final res = await Process.run('pdftoppm', [
        '-f',
        '${page + 1}',
        '-singlefile',
        '-r',
        '$dpi',
        '-png',
        pdf.path,
        prefix,
      ]);
      expect(res.exitCode, 0, reason: res.stderr.toString());
      final png = await File('$prefix.png').readAsBytes();
      final codec = await ui.instantiateImageCodec(png);
      final img = (await codec.getNextFrame()).image;
      codec.dispose();
      try {
        final rgba = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
        yield PdfRaster(img.width, img.height, rgba!.buffer.asUint8List());
      } finally {
        img.dispose();
      }
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<({Uint8List rgba, int width, int height})> _renderPdfWithPoppler(
  File pdf,
  Directory temp,
  String tag, {
  double dpi = 400,
}) async {
  final prefix = '${temp.path}/$tag';
  final res = await Process.run('pdftoppm', [
    '-f',
    '1',
    '-singlefile',
    '-cropbox',
    '-r',
    '$dpi',
    '-png',
    pdf.path,
    prefix,
  ]);
  expect(res.exitCode, 0, reason: res.stderr.toString());
  final png = await File('$prefix.png').readAsBytes();
  final codec = await ui.instantiateImageCodec(png);
  final img = (await codec.getNextFrame()).image;
  codec.dispose();
  try {
    final data = (await img.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!.buffer.asUint8List();
    return (rgba: data, width: img.width, height: img.height);
  } finally {
    img.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late PrintingPlatform originalPrinting;
  late bool hasPoppler;

  setUpAll(() async {
    try {
      hasPoppler = (await Process.run('pdftoppm', ['-v'])).exitCode == 0;
    } on ProcessException {
      hasPoppler = false;
    }
  });

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('pdf_text_quality_');
    originalPrinting = PrintingPlatform.instance;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('net.nfet.printing'),
          (_) async => {'canRaster': false},
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => temp.path,
        );
  });

  tearDown(() async {
    PrintingPlatform.instance = originalPrinting;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await temp.delete(recursive: true);
  });

  group('PdfFontRegistry', () {
    test('maps PDF BaseFont names and parses bold/italic hints cleanly', () {
      expect(
        PdfFontRegistry.mapPdfFontToFamily('ABCDEE+Calibri-Bold'),
        PdfFontRegistry.carlito,
      );
      expect(
        PdfFontRegistry.mapPdfFontToFamily('ArialMT'),
        PdfFontRegistry.liberationSans,
      );
      expect(
        PdfFontRegistry.mapPdfFontToFamily('TimesNewRomanPS-BoldItalicMT'),
        PdfFontRegistry.liberationSerif,
      );
      expect(
        PdfFontRegistry.mapPdfFontToFamily('CourierNewPSMT'),
        PdfFontRegistry.liberationMono,
      );
      expect(
        PdfFontRegistry.mapPdfFontToFamily('DejaVuSansMono'),
        PdfFontRegistry.liberationMono,
      );
      expect(
        PdfFontRegistry.mapPdfFontToFamily('OpenSans-Regular'),
        PdfFontRegistry.liberationSans,
      );

      final calBold = PdfFontRegistry.parseFontStyle(
        'BCDGEE+Calibri-Bold',
        const [sf.PdfFontStyle.regular],
      );
      expect(calBold.isBold, isTrue);
      expect(calBold.isItalic, isFalse);

      final timesBi = PdfFontRegistry.parseFontStyle(
        'TimesNewRomanPS-BoldItalicMT',
        const [],
      );
      expect(timesBi.isBold, isTrue);
      expect(timesBi.isItalic, isTrue);

      final generic = PdfFontRegistry.parseFontStyle('F1', const []);
      expect(generic.isBold, isNull);
      expect(generic.isItalic, isNull);

      expect(PdfFontRegistry.formatSize(12.0), '12');
      expect(PdfFontRegistry.formatSize(6.5), '6.5');
      expect(PdfFontRegistry.normalizeFamily('Roboto'), PdfFontRegistry.liberationSans);
      expect(PdfFontRegistry.normalizeFamily('serif'), PdfFontRegistry.liberationSerif);
      expect(PdfFontRegistry.normalizeFamily('monospace'), PdfFontRegistry.liberationMono);
    });

    test('resolveVectorFamily handles Latin, Cyrillic, Rupee, and non-Latin scripts', () async {
      expect(
        await PdfFontRegistry.resolveVectorFamily(
          PdfFontRegistry.carlito,
          isBold: true,
          isItalic: false,
          text: 'Evalu Café Привет Ω ₹100',
        ),
        PdfFontRegistry.carlito,
      );
      // ₹ is absent in LiberationSans -> falls back cleanly to Carlito (vector).
      expect(
        await PdfFontRegistry.resolveVectorFamily(
          PdfFontRegistry.liberationSans,
          isBold: false,
          isItalic: false,
          text: '₹500',
        ),
        PdfFontRegistry.carlito,
      );
      // Devanagari / CJK -> null so callers trigger high-DPI raster fallback.
      expect(
        await PdfFontRegistry.resolveVectorFamily(
          PdfFontRegistry.carlito,
          isBold: false,
          isItalic: false,
          text: 'नमस्ते',
        ),
        isNull,
      );
    });
  });

  group('Color sampling, metadata, and crisp vector text editing', () {
    Future<File> buildCalendarTablePdf() async {
      final boldBytes = await File(
        'assets/fonts/Carlito-Bold.ttf',
      ).readAsBytes();
      final doc = sf.PdfDocument();
      doc.pageSettings.size = const Size(595, 842);
      doc.pageSettings.margins.all = 0;
      final page = doc.pages.add();
      final g = page.graphics;
      // Light blue row matching user screenshot rgb(193, 228, 245).
      g.drawRectangle(
        brush: sf.PdfSolidBrush(sf.PdfColor(193, 228, 245)),
        bounds: const Rect.fromLTWH(40, 100, 280, 36),
      );
      // Separate right column cell on the same baseline to test gap splitting.
      g.drawRectangle(
        brush: sf.PdfSolidBrush(sf.PdfColor(255, 255, 255)),
        bounds: const Rect.fromLTWH(340, 100, 200, 36),
      );
      final font = sf.PdfTrueTypeFont(boldBytes, 6.5);
      final black = sf.PdfSolidBrush(sf.PdfColor(0, 0, 0));
      g.drawString(
        'Mid Semester Evaluation of',
        font,
        brush: black,
        bounds: const Rect.fromLTWH(45, 110, 260, 16),
        format: sf.PdfStringFormat(alignment: sf.PdfTextAlignment.center),
      );
      g.drawString(
        'NotesColumn',
        font,
        brush: black,
        bounds: const Rect.fromLTWH(350, 110, 120, 16),
      );
      final file = File('${temp.path}/calendar.pdf');
      await file.writeAsBytes(await doc.save());
      doc.dispose();
      return file;
    }

    test('core-pixel sampling recovers pure black ink on small light-blue text and preserves font metadata', () async {
      if (!hasPoppler) {
        markTestSkipped('Requires pdftoppm (Poppler).');
        return;
      }
      PrintingPlatform.instance = _PopplerRaster(temp);
      final pdf = await buildCalendarTablePdf();
      final info = (await PdfService.instance.pageInfos(pdf)).first;
      final runs = await PdfService.instance.detectPageRuns(pdf, 0);

      final evalWord = runs.words.firstWhere((r) => r.match.text == 'Evaluation');
      expect(evalWord.fontName.toLowerCase(), contains('carlito'));
      expect(evalWord.fontSize, closeTo(6.5, 0.2));
      expect(evalWord.isBold, isTrue);
      expect(evalWord.isItalic, isFalse);

      // Line segmentation must keep the right-hand table column separate.
      final evalLine = runs.lines.firstWhere(
        (r) => r.match.text.contains('Evaluation'),
        orElse: () => throw StateError(
          'No line with Evaluation; got: ${runs.lines.map((r) => r.match.text).toList()}',
        ),
      );
      expect(evalLine.match.text, contains('Mid'));
      expect(evalLine.match.text, contains('Semester'));
      expect(evalLine.match.text, contains('of'));
      expect(evalLine.match.text, isNot(contains('NotesColumn')));

      final previewPng = await PdfService.instance.renderPage(
        pdf,
        0,
        maxSize: 1600,
      );
      final props = await PdfService.detectFontProperties(
        previewPng,
        evalWord.match.rect,
        info,
        run: evalWord,
      );
      expect(props.fontFamily, PdfFontRegistry.carlito);
      expect(props.fontSize, closeTo(6.5, 0.2));
      expect(props.isBold, isTrue);
      // Background matches rgb(193, 228, 245).
      expect((props.bg.r * 255).round(), closeTo(193, 4));
      expect((props.bg.g * 255).round(), closeTo(228, 4));
      expect((props.bg.b * 255).round(), closeTo(245, 4));
      // Ink must be deep black (not washed-out #424E54).
      expect((props.fg.r * 255).round(), lessThan(20));
      expect((props.fg.g * 255).round(), lessThan(20));
      expect((props.fg.b * 255).round(), lessThan(20));
    });

    test('replaceTextMatches writes crisp pure-black vector text aligned with original line', () async {
      if (!hasPoppler) {
        markTestSkipped('Requires pdftoppm (Poppler).');
        return;
      }
      PrintingPlatform.instance = _PopplerRaster(temp);
      final pdf = await buildCalendarTablePdf();
      final runs = await PdfService.instance.detectPageRuns(pdf, 0);
      final evalWord = runs.words.firstWhere((r) => r.match.text == 'Evaluation');

      final edited = await PdfService.instance.replaceTextMatches(
        pdf,
        [evalWord.match],
        'Evalu',
        fontFamily: PdfFontRegistry.carlito,
        fontSize: evalWord.fontSize,
        isBold: true,
        alignment: TextAlign.left,
      );

      // Must contain real vector text (extractable and no stamped image XObject).
      final checkDoc = sf.PdfDocument(inputBytes: await edited.readAsBytes());
      final extractedText = sf.PdfTextExtractor(checkDoc).extractText();
      checkDoc.dispose();
      expect(extractedText, contains('Evalu'));
      expect(
        String.fromCharCodes(await edited.readAsBytes()),
        isNot(contains('/Subtype /Image')),
      );

      // Verify at 400 DPI: deep black ink and aligned vertical band.
      final info = (await PdfService.instance.pageInfos(edited)).first;
      final img = await _renderPdfWithPoppler(edited, temp, 'edited_400', dpi: 400);
      final sx = img.width / info.effectiveWidth;
      final sy = img.height / info.effectiveHeight;
      final evalBox = PdfService.mapRectToUpright(evalWord.match.rect, info);
      final midWord = runs.words.firstWhere((r) => r.match.text == 'Semester');
      final midBox = PdfService.mapRectToUpright(midWord.match.rect, info);

      ({int minR, int minG, int minB, int minY, int maxY}) inspect(
        ({double left, double top, double width, double height}) box,
      ) {
        var minR = 255, minG = 255, minB = 255, minY = img.height, maxY = -1;
        for (var y = (box.top * sy).floor().clamp(0, img.height - 1);
            y < ((box.top + box.height) * sy).ceil().clamp(0, img.height);
            y++) {
          for (var x = (box.left * sx).floor().clamp(0, img.width - 1);
              x < ((box.left + box.width) * sx).ceil().clamp(0, img.width);
              x++) {
            final i = (y * img.width + x) * 4;
            final r = img.rgba[i], g = img.rgba[i + 1], b = img.rgba[i + 2];
            if (r < 120 && g < 120 && b < 120) {
              if (r < minR) minR = r;
              if (g < minG) minG = g;
              if (b < minB) minB = b;
              if (y < minY) minY = y;
              if (y > maxY) maxY = y;
            }
          }
        }
        return (minR: minR, minG: minG, minB: minB, minY: minY, maxY: maxY);
      }

      final origStats = inspect(midBox);
      final newStats = inspect(evalBox);
      // Darkest ink in Evalu must match pure black (#000000), not #424E54.
      expect(newStats.minR, lessThanOrEqualTo(10));
      expect(newStats.minG, lessThanOrEqualTo(10));
      expect(newStats.minB, lessThanOrEqualTo(10));
      // Vertical cap/baseline alignment within ~3px at 400 DPI (~0.5pt).
      expect((newStats.minY - origStats.minY).abs(), lessThanOrEqualTo(6));
      expect((newStats.maxY - origStats.maxY).abs(), lessThanOrEqualTo(6));

      // Also test line-level centered replacement (no gap after shortening).
      final evalLine = runs.lines.firstWhere(
        (r) => r.match.text.contains('Mid Semester Evaluation of'),
        orElse: () => throw StateError(
          'No full line; got: ${runs.lines.map((r) => r.match.text).toList()}',
        ),
      );
      final lineEdited = await PdfService.instance.replaceTextMatches(
        pdf,
        [evalLine.match],
        'Mid Semester Evalu of',
        fontFamily: PdfFontRegistry.carlito,
        fontSize: evalLine.fontSize,
        isBold: true,
        alignment: TextAlign.center,
      );
      final lineDoc = sf.PdfDocument(inputBytes: await lineEdited.readAsBytes());
      expect(
        sf.PdfTextExtractor(lineDoc).extractText(),
        contains('Mid Semester Evalu of'),
      );
      lineDoc.dispose();
    });

    test('vector replacement preserves password encryption and falls back cleanly for Devanagari', () async {
      final pdf = await buildCalendarTablePdf();
      final enc = await PdfService.instance.encrypt(pdf, 'pw123');
      final runs = await PdfService.instance.detectPageRuns(
        enc,
        0,
        password: 'pw123',
      );
      final evalWord = runs.words.firstWhere((r) => r.match.text == 'Evaluation');
      final editedEnc = await PdfService.instance.replaceTextMatches(
        enc,
        [evalWord.match],
        'Evalu',
        password: 'pw123',
        foreground: const Color(0xFF000000),
        background: const Color(0xFFC1E4F5),
      );
      final engine = Pdf();
      final opened = await engine.open(
        FileSource(editedEnc),
        password: 'pw123',
      );
      expect(opened.isEncrypted, isTrue);
      await opened.dispose();
      await engine.dispose();

      // Devanagari falls back to high-DPI raster patch without crashing.
      final devEdited = await PdfService.instance.replaceTextMatches(
        pdf,
        [evalWord.match],
        'मूल्यांकन',
        foreground: const Color(0xFF000000),
        background: const Color(0xFFC1E4F5),
      );
      expect(await PdfService.instance.pageCount(devEdited), 1);
      expect(
        String.fromCharCodes(await devEdited.readAsBytes()),
        contains('/Subtype /Image'),
      );
    });

    test('stampVectorTextElements renders vector text cleanly across rotations', () async {
      final base = File('${temp.path}/add_vec.pdf');
      final doc = sf.PdfDocument();
      doc.pageSettings.size = const Size(400, 600);
      doc.pages.add();
      await base.writeAsBytes(await doc.save());
      doc.dispose();

      for (final deg in [0, 90, 180, 270]) {
        final rot = await PdfService.instance.organize(
          base,
          pages: [0],
          rotations: deg == 0 ? {} : {0: deg},
        );
        final info = (await PdfService.instance.pageInfos(rot)).first;
        final res = await PdfService.instance.stampVectorTextElements(
          rot,
          0,
          info,
          const [
            PdfVectorTextStamp(
              text: 'VectorNote',
              xFrac: 0.1,
              yFrac: 0.1,
              fontSize: 16,
              color: Color(0xFF000000),
              bgColor: Color(0x00000000),
              fontFamily: PdfFontRegistry.carlito,
              isBold: true,
              isItalic: false,
            ),
          ],
        );
        expect(res.fallbackElements, isEmpty);
        final sfDoc = sf.PdfDocument(inputBytes: await res.file.readAsBytes());
        expect(sf.PdfTextExtractor(sfDoc).extractText(), contains('VectorNote'));
        sfDoc.dispose();
        expect(
          String.fromCharCodes(await res.file.readAsBytes()),
          isNot(contains('/Subtype /Image')),
        );
      }
    });

    testWidgets('TextEditorScreen exposes Word/Line toggle and font alignment controls', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pdf = await tester.runAsync(buildCalendarTablePdf);
      final size = (await tester.runAsync(() => pdf!.length()))!;
      FilePicker.platform = _TestPicker([
        PlatformFile(name: 'calendar.pdf', size: size, path: pdf!.path),
      ]);

      await tester.pumpWidget(const MaterialApp(home: TextEditorScreen()));
      await tester.tap(find.text('Pick PDF'));
      for (var i = 0; i < 200; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find.byType(Image).evaluate().isNotEmpty) break;
      }
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('Word'), findsOneWidget);
      expect(find.text('Line'), findsOneWidget);

      await tester.tap(find.text('Line'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    test('all 16 bundled TTFs load with valid cmap and metrics', () async {
      for (final c in PdfFontRegistry.choices) {
        for (final b in [false, true]) {
          for (final it in [false, true]) {
            final bytes = await PdfFontRegistry.loadFontBytes(
              c.family,
              isBold: b,
              isItalic: it,
            );
            expect(bytes.length, greaterThan(100000));
            final m = await PdfFontRegistry.fontMetrics(
              c.family,
              isBold: b,
              isItalic: it,
            );
            expect(m.ascent, inInclusiveRange(0.5, 1.3));
            expect(m.descent, inInclusiveRange(0.1, 0.5));
            expect(
              await PdfFontRegistry.coversText(
                c.family,
                isBold: b,
                isItalic: it,
                text: 'Hello Café Привет Ω 123',
              ),
              isTrue,
            );
          }
        }
      }
    });

    test('CropBox with /Rotate 90 aligns both vector and Devanagari fallback and Add Text', () async {
      if (!hasPoppler) {
        markTestSkipped('Requires pdftoppm (Poppler).');
        return;
      }
      PrintingPlatform.instance = _PopplerRaster(temp);
      final crop = File('${temp.path}/crop_rot.pdf');
      await crop.writeAsString('''%PDF-1.4
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /Rotate 90 /MediaBox [0 0 600 800] /CropBox [50 60 550 720] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >> endobj
4 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj
5 0 obj << /Length 42 >> stream
BT /F1 20 Tf 100 600 Td (CropRot90) Tj ET
endstream endobj
xref
0 6
0000000000 65535 f 
0000000009 00000 n 
0000000058 00000 n 
0000000115 00000 n 
0000000275 00000 n 
0000000345 00000 n 
trailer << /Size 6 /Root 1 0 R >>
startxref
437
%%EOF
''');
      ({int minX, int minY, int maxX, int maxY, int count}) bbox(
        ({Uint8List rgba, int width, int height}) img,
        bool Function(int r, int g, int b) pred,
      ) {
        var minX = img.width, minY = img.height, maxX = -1, maxY = -1, count = 0;
        for (var y = 0; y < img.height; y++) {
          for (var x = 0; x < img.width; x++) {
            final i = (y * img.width + x) * 4;
            if (pred(img.rgba[i], img.rgba[i + 1], img.rgba[i + 2])) {
              count++;
              if (x < minX) minX = x;
              if (x > maxX) maxX = x;
              if (y < minY) minY = y;
              if (y > maxY) maxY = y;
            }
          }
        }
        return (minX: minX, minY: minY, maxX: maxX, maxY: maxY, count: count);
      }

      // pageInfos must report the visible CropBox size (500x660), not 600x800.
      final info = (await PdfService.instance.pageInfos(crop)).first;
      expect(info.width, closeTo(500, 0.5));
      expect(info.height, closeTo(660, 0.5));

      final orig = bbox(
        await _renderPdfWithPoppler(crop, temp, 'cr_orig', dpi: 72),
        (r, g, b) => r < 100 && g < 100 && b < 100,
      );
      final runs = await PdfService.instance.detectPageRuns(crop, 0);

      for (final entry in [('vec', 'OK'), ('dev', 'नमस्ते')]) {
        final ed = await PdfService.instance.replaceTextMatches(
          crop,
          [runs.words.first.match],
          entry.$2,
          background: const Color(0xFF00FF00),
          foreground: const Color(0xFFFF0000),
        );
        final patch = bbox(
          await _renderPdfWithPoppler(ed, temp, 'cr_${entry.$1}', dpi: 72),
          (r, g, b) => g > 180 && r < 80 && b < 80,
        );
        expect(patch.count, greaterThan(100), reason: entry.$1);
        expect(patch.minX, lessThanOrEqualTo(orig.minX + 2), reason: entry.$1);
        expect(patch.maxX, greaterThanOrEqualTo(orig.maxX - 2), reason: entry.$1);
        expect(patch.minY, lessThanOrEqualTo(orig.minY + 2), reason: entry.$1);
        expect(patch.maxY, greaterThanOrEqualTo(orig.maxY - 2), reason: entry.$1);
      }

      // Add Text on CropBox /Rotate 90 lands at 10% of effective 660x500 -> (66, 50).
      final added = await PdfService.instance.stampVectorTextElements(
        crop,
        0,
        info,
        const [
          PdfVectorTextStamp(
            text: 'ADD',
            xFrac: 0.1,
            yFrac: 0.1,
            fontSize: 20,
            color: Color(0xFFFF0000),
            bgColor: Color(0x00000000),
            fontFamily: PdfFontRegistry.carlito,
            isBold: true,
            isItalic: false,
          ),
        ],
      );
      final red = bbox(
        await _renderPdfWithPoppler(added.file, temp, 'cr_add', dpi: 72),
        (r, g, b) => r > 180 && g < 80 && b < 80,
      );
      expect(red.minX, closeTo(66, 4));
      expect(red.minY, closeTo(50, 10));
    });

    test('color sampling handles white-on-navy, red-on-white, tight borders, alignment, opacity, and regular Helvetica', () async {
      if (!hasPoppler) {
        markTestSkipped('Requires pdftoppm (Poppler).');
        return;
      }
      PrintingPlatform.instance = _PopplerRaster(temp);
      final bold = await File('assets/fonts/LiberationSans-Bold.ttf').readAsBytes();
      final doc = sf.PdfDocument();
      doc.pageSettings.size = const Size(500, 500);
      doc.pageSettings.margins.all = 0;
      final g = doc.pages.add().graphics;
      final font = sf.PdfTrueTypeFont(bold, 10);

      g.drawRectangle(
        brush: sf.PdfSolidBrush(sf.PdfColor(13, 71, 161)),
        bounds: const Rect.fromLTWH(20, 40, 150, 24),
      );
      g.drawString(
        'WhiteNavy',
        font,
        brush: sf.PdfSolidBrush(sf.PdfColor(255, 255, 255)),
        bounds: const Rect.fromLTWH(30, 46, 120, 14),
      );
      g.drawString(
        'RedInk',
        font,
        brush: sf.PdfSolidBrush(sf.PdfColor(198, 40, 40)),
        bounds: const Rect.fromLTWH(30, 100, 120, 14),
      );
      g.drawRectangle(
        brush: sf.PdfSolidBrush(sf.PdfColor(193, 228, 245)),
        bounds: const Rect.fromLTWH(20, 160, 120, 14),
      );
      g.drawLine(sf.PdfPen(sf.PdfColor(0, 0, 0), width: 1.5), const Offset(20, 160), const Offset(140, 160));
      g.drawLine(sf.PdfPen(sf.PdfColor(0, 0, 0), width: 1.5), const Offset(20, 174), const Offset(140, 174));
      g.drawString(
        'TightCell',
        font,
        brush: sf.PdfSolidBrush(sf.PdfColor(0, 0, 0)),
        bounds: const Rect.fromLTWH(30, 161, 100, 12),
      );
      g.drawString(
        'EvaluationLong',
        sf.PdfTrueTypeFont(bold, 12),
        brush: sf.PdfSolidBrush(sf.PdfColor(0, 0, 0)),
        bounds: const Rect.fromLTWH(30, 220, 180, 16),
      );
      final f = File('${temp.path}/reg_colors.pdf');
      await f.writeAsBytes(await doc.save());
      doc.dispose();

      final info = (await PdfService.instance.pageInfos(f)).first;
      final png = await PdfService.instance.renderPage(f, 0, maxSize: 1600);
      final runs = await PdfService.instance.detectPageRuns(f, 0);

      final wn = await PdfService.detectFontProperties(
        png,
        runs.words.firstWhere((r) => r.match.text == 'WhiteNavy').match.rect,
        info,
        run: runs.words.firstWhere((r) => r.match.text == 'WhiteNavy'),
      );
      expect((wn.bg.r * 255).round(), closeTo(13, 3));
      expect((wn.bg.b * 255).round(), closeTo(161, 3));
      expect((wn.fg.r * 255).round(), greaterThan(245));

      final ri = await PdfService.detectFontProperties(
        png,
        runs.words.firstWhere((r) => r.match.text == 'RedInk').match.rect,
        info,
        run: runs.words.firstWhere((r) => r.match.text == 'RedInk'),
      );
      expect((ri.fg.r * 255).round(), closeTo(198, 6));
      expect((ri.fg.g * 255).round(), closeTo(40, 6));

      final tc = await PdfService.detectFontProperties(
        png,
        runs.words.firstWhere((r) => r.match.text == 'TightCell').match.rect,
        info,
        run: runs.words.firstWhere((r) => r.match.text == 'TightCell'),
      );
      expect((tc.bg.r * 255).round(), closeTo(193, 4));
      expect((tc.fg.r * 255).round(), lessThan(15));

      // Verify left/center/right alignment and opacity=0.5.
      final ev = runs.words.firstWhere((r) => r.match.text == 'EvaluationLong');
      final centers = <TextAlign, double>{};
      for (final align in [TextAlign.left, TextAlign.center, TextAlign.right]) {
        final out = await PdfService.instance.replaceTextMatches(
          f,
          [ev.match],
          'Hi',
          fontFamily: PdfFontRegistry.carlito,
          fontSize: ev.fontSize,
          isBold: true,
          alignment: align,
          foreground: const Color(0xFFFF0000),
          background: const Color(0xFFFFFFFF),
        );
        final img = await _renderPdfWithPoppler(out, temp, 'reg_al_${align.name}', dpi: 144);
        var minX = img.width, maxX = -1;
        for (var y = 0; y < img.height; y++) {
          for (var x = 0; x < img.width; x++) {
            final i = (y * img.width + x) * 4;
            if (img.rgba[i] > 180 && img.rgba[i + 1] < 80 && img.rgba[i + 2] < 80) {
              if (x < minX) minX = x;
              if (x > maxX) maxX = x;
            }
          }
        }
        centers[align] = (minX + maxX) / 2;
      }
      expect(
        centers[TextAlign.left]!,
        lessThan(centers[TextAlign.center]! - 12),
        reason: 'centers=$centers',
      );
      expect(
        centers[TextAlign.center]!,
        lessThan(centers[TextAlign.right]! - 12),
        reason: 'centers=$centers',
      );

      final faded = await PdfService.instance.replaceTextMatches(
        f,
        [ev.match],
        'Fade',
        fontFamily: PdfFontRegistry.carlito,
        fontSize: ev.fontSize,
        isBold: true,
        opacity: 0.5,
        foreground: const Color(0xFF000000),
        background: const Color(0xFFFFFFFF),
      );
      final fimg = await _renderPdfWithPoppler(faded, temp, 'reg_fade', dpi: 144);
      final fbox = PdfService.mapRectToUpright(ev.match.rect, info);
      final fsx = fimg.width / info.effectiveWidth;
      final fsy = fimg.height / info.effectiveHeight;
      var minGray = 255;
      for (var y = (fbox.top * fsy).floor(); y < ((fbox.top + fbox.height) * fsy).ceil(); y++) {
        for (var x = (fbox.left * fsx).floor(); x < ((fbox.left + fbox.width) * fsx).ceil(); x++) {
          final i = (y * fimg.width + x) * 4;
          if (fimg.rgba[i] < minGray) minGray = fimg.rgba[i];
        }
      }
      expect(minGray, inInclusiveRange(105, 150));

      // Regular unembedded Helvetica (10pt) must not trigger false bold.
      final scaled = File('${temp.path}/scaled_reg.pdf');
      await scaled.writeAsString('''%PDF-1.4
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >> endobj
4 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj
5 0 obj << /Length 124 >> stream
BT /F1 1 Tf 12 0 0 12 50 700 Tm (TmScaled) Tj ET
q 0.5 0 0 0.5 0 0 cm BT /F1 20 Tf 100 1300 Td (CtmScaled) Tj ET Q
endstream endobj
xref
0 6
0000000000 65535 f 
0000000009 00000 n 
0000000058 00000 n 
0000000115 00000 n 
0000000244 00000 n 
0000000314 00000 n 
trailer << /Size 6 /Root 1 0 R >>
startxref
489
%%EOF
''');
      final sInfo = (await PdfService.instance.pageInfos(scaled)).first;
      final sPng = await PdfService.instance.renderPage(scaled, 0, maxSize: 1600);
      final sRuns = await PdfService.instance.detectPageRuns(scaled, 0);
      for (final w in sRuns.words) {
        final p = await PdfService.detectFontProperties(sPng, w.match.rect, sInfo, run: w);
        expect(p.isBold, isFalse, reason: w.match.text);
      }
    });

    test('encrypted auto-sampled white-on-navy preserves white ink inside navy rect', () async {
      if (!hasPoppler) {
        markTestSkipped('Requires pdftoppm (Poppler).');
        return;
      }
      PrintingPlatform.instance = _PopplerRaster(temp);
      final bold = await File('assets/fonts/Carlito-Bold.ttf').readAsBytes();
      final doc = sf.PdfDocument();
      doc.pageSettings.size = const Size(400, 400);
      doc.pageSettings.margins.all = 0;
      final g = doc.pages.add().graphics;
      g.drawRectangle(
        brush: sf.PdfSolidBrush(sf.PdfColor(13, 71, 161)),
        bounds: const Rect.fromLTWH(20, 40, 200, 30),
      );
      g.drawString(
        'SecretWord',
        sf.PdfTrueTypeFont(bold, 12),
        brush: sf.PdfSolidBrush(sf.PdfColor(255, 255, 255)),
        bounds: const Rect.fromLTWH(30, 48, 160, 16),
      );
      final src = File('${temp.path}/enc_wn.pdf');
      await src.writeAsBytes(await doc.save());
      doc.dispose();

      final enc = await PdfService.instance.encrypt(src, 'pw999');
      final runs = await PdfService.instance.detectPageRuns(enc, 0, password: 'pw999');
      final edited = await PdfService.instance.replaceTextMatches(
        enc,
        [runs.words.first.match],
        'Revealed',
        password: 'pw999',
        fontFamily: PdfFontRegistry.carlito,
        fontSize: 12,
        isBold: true,
      );
      final dec = await PdfService.instance.decrypt(edited, 'pw999');
      final img = await _renderPdfWithPoppler(dec, temp, 'enc_wn_out', dpi: 144);
      // Sample strictly inside the navy rect (20..220, 40..70) at 2x (144 DPI).
      var whiteCount = 0;
      for (var y = 84; y < 136; y++) {
        for (var x = 44; x < 436; x++) {
          final i = (y * img.width + x) * 4;
          if (img.rgba[i] > 220 && img.rgba[i + 1] > 220 && img.rgba[i + 2] > 220) {
            whiteCount++;
          }
        }
      }
      expect(whiteCount, greaterThan(40));
    });

    testWidgets('Dark Mode Edit Text preview stays legible and does not pollute Add Text defaults', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pdf = await tester.runAsync(buildCalendarTablePdf);
      final size = (await tester.runAsync(() => pdf!.length()))!;
      FilePicker.platform = _TestPicker([
        PlatformFile(name: 'calendar.pdf', size: size, path: pdf!.path),
      ]);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: const TextEditorScreen(),
        ),
      );
      await tester.tap(find.text('Pick PDF'));
      for (var i = 0; i < 200; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find.byType(Image).evaluate().isNotEmpty) break;
      }

      // Locate the GestureDetector child whose border marks a word tap target.
      final wordTarget = find.byWidgetPredicate(
        (w) =>
            w is GestureDetector &&
            w.child is Container &&
            (w.child! as Container).decoration is BoxDecoration &&
            ((w.child! as Container).decoration! as BoxDecoration).border != null,
      );
      expect(wordTarget, findsWidgets);
      final beforeCount = (await tester.runAsync(
        () => PdfService.instance.detectPageRuns(pdf, 0),
      ))!
          .words
          .length;
      await tester.tap(wordTarget.first);
      for (var i = 0; i < 200; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find.text('Apply Text').evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();
      expect(find.text('Apply Text'), findsOneWidget);
      await tester.tap(find.text('Apply Text'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 300; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find.text('Apply Text').evaluate().isEmpty &&
            find.byType(Image).evaluate().isNotEmpty &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty &&
            find.byType(CircularProgressIndicator).evaluate().isEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Text'));
      await tester.pump();
      final pageRect = tester.getRect(find.byType(Image));
      await tester.tapAt(Offset(pageRect.left + 60, pageRect.top + 300));
      await tester.pumpAndSettle();
      expect(find.text('Add New Text'), findsOneWidget);
      final sizeField = tester.widget<TextField>(find.byType(TextField).at(1));
      // Must stay 18pt, not polluted by the 6.5pt table word we just edited.
      expect(sizeField.controller?.text, '18');
      final textField = tester.widget<TextField>(find.byType(TextField).first);
      // Dark Mode black-on-transparent preview gets a light neutral backdrop.
      expect(textField.decoration?.filled, isTrue);
      expect(textField.decoration?.fillColor, const Color(0xFFF5F5F5));
      // Add a vector note and burn it; switching back to Edit Text must refresh runs.
      await tester.enterText(find.byType(TextField).first, 'BurnedWord');
      await tester.tap(find.text('Apply Text'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Apply & Save Page Edits'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 300; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find.text('Edits applied & saved to PDF!').evaluate().isNotEmpty &&
            find.byType(Image).evaluate().isNotEmpty &&
            find.byType(CircularProgressIndicator).evaluate().isEmpty) {
          break;
        }
      }
      await tester.pump();
      await tester.tap(find.text('Edit Text'));
      await tester.pumpAndSettle();
      expect(wordTarget.evaluate().length, greaterThan(beforeCount));
      expect(tester.takeException(), isNull);
    });
  });
}
