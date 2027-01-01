import 'dart:io';
import 'dart:ui' as ui;

import 'package:campus_vault/features/pdf_tools/pdf_service.dart';
import 'package:campus_vault/features/pdf_tools/pdf_tools_screen.dart';
import 'package:campus_vault/features/pdf_tools/tools/compress_secure_screen.dart';
import 'package:campus_vault/features/pdf_tools/tools/convert_screen.dart';
import 'package:campus_vault/features/pdf_tools/tools/merge_split_screen.dart';
import 'package:campus_vault/features/pdf_tools/tools/organize_pages_screen.dart';
import 'package:campus_vault/features/pdf_tools/tools/text_editor_screen.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import 'package:campus_vault/features/pdf_tools/widgets/pdf_page_thumb.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart' as pdf_lib;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_manipulator/io.dart';
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:printing/printing.dart';
import 'package:printing/src/interface.dart';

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

class _TransparentRasterPlatform extends PrintingPlatform {
  final calls = <({Uint8List bytes, List<int>? pages, double dpi})>[];
  @override
  Future<PrintingInfo> info() async => const PrintingInfo(canRaster: true);
  @override
  Stream<PdfRaster> raster(
    Uint8List document,
    List<int>? pages,
    double dpi,
  ) async* {
    calls.add((bytes: document, pages: pages, dpi: dpi));
    for (final _ in pages ?? [0]) {
      // Transparent pixel — simulates Android PdfRenderer uninitialized bitmap.
      yield PdfRaster(1, 1, Uint8List.fromList([0, 0, 0, 0]));
    }
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() ready, {
  int maxSteps = 200,
}) async {
  for (var i = 0; i < maxSteps && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(ready(), isTrue, reason: 'Timed out waiting for condition');
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late File threePagePdf;
  late int threePagePdfSize;
  late PrintingPlatform originalPrinting;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('pdf_fixes_');
    originalPrinting = PrintingPlatform.instance;
    PdfPageThumb.clearCache();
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
    final doc = pw.Document();
    for (var i = 1; i <= 3; i++) {
      doc.addPage(
        pw.Page(
          pageFormat: pdf_lib.PdfPageFormat.a4,
          build: (_) => pw.Text('Page $i content'),
        ),
      );
    }
    threePagePdf = File('${temp.path}/three.pdf');
    await threePagePdf.writeAsBytes(await doc.save());
    threePagePdfSize = await threePagePdf.length();
  });

  tearDown(() async {
    PrintingPlatform.instance = originalPrinting;
    PdfPageThumb.clearCache();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await temp.delete(recursive: true);
  });

  group('Phase 1: Organize Pages', () {
    test(
      'render caches raster input, strips /Encrypt, composites on white, and groups mixed page sizes',
      () async {
        final raster = _TransparentRasterPlatform();
        PrintingPlatform.instance = raster;

        final mixed = File('${temp.path}/mixed.pdf');
        final doc = pw.Document();
        doc.addPage(
          pw.Page(
            pageFormat: pdf_lib.PdfPageFormat.a4,
            build: (_) => pw.Text('A4'),
          ),
        );
        doc.addPage(
          pw.Page(
            pageFormat: const pdf_lib.PdfPageFormat(3000, 4000),
            build: (_) => pw.Text('Poster'),
          ),
        );
        await mixed.writeAsBytes(await doc.save());

        final outs = await PdfService.instance.pdfToImages(mixed, maxSize: 1000);
        expect(outs.length, 2);
        // Mixed sizes must use two separate raster batches with per-group DPI.
        expect(raster.calls.length, 2);
        expect(raster.calls[0].dpi, closeTo(72 * 1000 / 841.89, 0.2));
        expect(raster.calls[1].dpi, closeTo(72 * 1000 / 4000, 0.05));
        // Transparent bitmap must be composited onto opaque white.
        final codec = await ui.instantiateImageCodec(await outs[0].readAsBytes());
        final img = (await codec.getNextFrame()).image;
        codec.dispose();
        final rgba = (await img.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!.buffer.asUint8List();
        img.dispose();
        expect(rgba.take(4), [255, 255, 255, 255]);

        // Encrypted render input must be genuinely stripped of /Encrypt and cached.
        final enc = await PdfService.instance.encrypt(threePagePdf, 'pw');
        raster.calls.clear();
        await PdfService.instance.renderPage(enc, 0, password: 'pw');
        await PdfService.instance.renderPage(enc, 1, password: 'pw');
        expect(raster.calls.length, 2);
        expect(identical(raster.calls[0].bytes, raster.calls[1].bytes), isTrue);
        expect(String.fromCharCodes(raster.calls[0].bytes), isNot(contains('/Encrypt')));
        final engine = Pdf();
        final opened = await engine.open(MemorySource(raster.calls[0].bytes));
        expect(opened.isEncrypted, isFalse);
        await opened.dispose();
        await engine.dispose();
      },
    );

    testWidgets('delete, undo, restore last page, rotate and export work cleanly', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      FilePicker.platform = _TestPicker([
        PlatformFile(
          name: 'three.pdf',
          size: threePagePdfSize,
          path: threePagePdf.path,
        ),
      ]);

      await tester.pumpWidget(const MaterialApp(home: OrganizePagesScreen()));
      await tester.tap(find.text('Pick PDF'));
      await _waitFor(
        tester,
        () => find.byTooltip('Delete').evaluate().length == 3,
      );

      // Delete all 3 pages -> empty state with Restore last page button.
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byTooltip('Delete').first);
        await tester.pump();
      }
      expect(find.text('Restore last page'), findsOneWidget);
      await tester.tap(find.text('Restore last page'));
      await tester.pump();
      expect(find.byTooltip('Delete'), findsOneWidget);

      // Undo remaining deletes via AppBar button.
      await tester.tap(find.byTooltip('Undo delete'));
      await tester.pump();
      await tester.tap(find.byTooltip('Undo delete'));
      await tester.pump();
      expect(find.byTooltip('Delete'), findsNWidgets(3));

      // Rotate page 1 (90°) and delete page 2, then export.
      await tester.tap(find.byTooltip('Rotate').first);
      await tester.pump();
      await tester.tap(find.byTooltip('Delete').at(1));
      await tester.pump();
      await tester.tap(find.byTooltip('Export'));
      await _waitFor(
        tester,
        () => find.text('PDF exported').evaluate().isNotEmpty,
      );

      final outFiles = (await tester.runAsync(
        () => Directory('${temp.path}/pdf_tools')
            .list()
            .where((e) => e.path.endsWith('.pdf'))
            .cast<File>()
            .toList(),
      ))!;
      expect(outFiles.length, 1);
      final infos = (await tester.runAsync(
        () => PdfService.instance.pageInfos(outFiles.single),
      ))!;
      expect(infos.length, 2);
      expect(infos[0].rotation, 90);
      expect(infos[1].rotation, 0);
      expect(tester.takeException(), isNull);
    });
  });

  group('Phase 2: Merge & Split', () {
    test('parsePageRangesDetailed reports invalid and out-of-range tokens', () {
      final parsed = PdfService.parsePageRangesDetailed(
        '1-2, abc, 1-2-3, 5, 10, 0',
        pageCount: 6,
      );
      expect(parsed.pages, [0, 1, 4]);
      expect(parsed.invalidTokens, ['abc', '1-2-3']);
      expect(parsed.outOfRangeTokens, ['10', '0']);
    });

    testWidgets('Merge reports which PDF is password-protected', (tester) async {
      final secret = (await tester.runAsync(
        () => PdfService.instance.encrypt(threePagePdf, 'secret'),
      ))!;
      final secretSize = (await tester.runAsync(() => secret.length()))!;
      FilePicker.platform = _TestPicker([
        PlatformFile(
          name: 'three.pdf',
          size: threePagePdfSize,
          path: threePagePdf.path,
        ),
        PlatformFile(
          name: 'locked_report.pdf',
          size: secretSize,
          path: secret.path,
        ),
      ]);

      await tester.pumpWidget(const MaterialApp(home: MergeSplitScreen()));
      await tester.tap(find.text('Add PDFs'));
      await _waitFor(
        tester,
        () => find.text(secret.uri.pathSegments.last).evaluate().isNotEmpty,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Merge'));
      await _waitFor(
        tester,
        () => find.byType(SnackBar).evaluate().isNotEmpty,
      );
      expect(
        find.text(
          '"${secret.uri.pathSegments.last}" is password-protected. Unlock it first.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Split warns on invalid/out-of-range tokens instead of silently dropping them', (
      tester,
    ) async {
      FilePicker.platform = _TestPicker([
        PlatformFile(
          name: 'three.pdf',
          size: threePagePdfSize,
          path: threePagePdf.path,
        ),
      ]);
      await tester.pumpWidget(const MaterialApp(home: MergeSplitScreen()));
      await tester.tap(find.text('Split'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pick'));
      await _waitFor(
        tester,
        () => find.text('3 page(s)').evaluate().isNotEmpty,
      );
      await tester.enterText(find.byType(TextField).first, '1, xyz, 9');
      await tester.tap(find.widgetWithText(FilledButton, 'Split'));
      await tester.pump();
      expect(
        find.textContaining('invalid: xyz'),
        findsOneWidget,
      );
      expect(
        find.textContaining('out of range (1–3): 9'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Phase 3: Convert', () {
    test('imagesToPdf gives clear error naming corrupt/unsupported image', () async {
      final bad = File('${temp.path}/broken.heic');
      await bad.writeAsBytes([0, 1, 2, 3, 4, 5]);
      await expectLater(
        PdfService.instance.imagesToPdf([bad]),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message.toString(),
            'message',
            contains('broken.heic'),
          ),
        ),
      );
    });

    testWidgets('ConvertScreen handles invalid image cleanly via SnackBar', (
      tester,
    ) async {
      final bad = File('${temp.path}/corrupt_photo.heic');
      await tester.runAsync(() => bad.writeAsBytes([0, 1, 2, 3]));
      final badSize = (await tester.runAsync(() => bad.length()))!;
      FilePicker.platform = _TestPicker([
        PlatformFile(name: 'corrupt_photo.heic', size: badSize, path: bad.path),
      ]);
      await tester.pumpWidget(const MaterialApp(home: ConvertScreen()));
      await tester.tap(find.text('Add images'));
      await _waitFor(
        tester,
        () => find.text('corrupt_photo.heic').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('Create PDF'));
      await _waitFor(
        tester,
        () => find.byType(SnackBar).evaluate().isNotEmpty,
      );
      expect(find.textContaining('corrupt_photo.heic'), findsAtLeastNWidgets(1));
      expect(tester.takeException(), isNull);
    });
  });

  group('Phase 4: Compress & Secure and Unlock', () {
    test('decrypt truly removes /Encrypt and rejects unencrypted PDFs', () async {
      final enc = await PdfService.instance.encrypt(threePagePdf, 'pw123');
      final dec = await PdfService.instance.decrypt(enc, 'pw123');
      expect(String.fromCharCodes(await dec.readAsBytes()), isNot(contains('/Encrypt')));
      final engine = Pdf();
      final opened = await engine.open(FileSource(dec));
      expect(opened.isEncrypted, isFalse);
      expect(opened.requiresPassword, isFalse);
      expect(await opened.extract(pages: PdfPages.all()), contains('Page 1'));
      await opened.dispose();

      // Owner-password-only PDF unlocked with blank password.
      final sfDoc = sf.PdfDocument();
      sfDoc.pages.add().graphics.drawString(
        'Permission locked',
        sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14),
      );
      sfDoc.security.algorithm = sf.PdfEncryptionAlgorithm.aesx256Bit;
      sfDoc.security.ownerPassword = 'ownerOnly';
      sfDoc.security.userPassword = '';
      sfDoc.security.permissions.add(sf.PdfPermissionsFlags.print);
      final ownerOnly = File('${temp.path}/owner_only.pdf');
      await ownerOnly.writeAsBytes(await sfDoc.save());
      sfDoc.dispose();

      final decOwner = await PdfService.instance.decrypt(ownerOnly, '');
      expect(String.fromCharCodes(await decOwner.readAsBytes()), isNot(contains('/Encrypt')));
      final openedOwner = await engine.open(FileSource(decOwner));
      expect(openedOwner.isEncrypted, isFalse);
      await openedOwner.dispose();
      await engine.dispose();

      // Rejects unencrypted PDF.
      await expectLater(
        PdfService.instance.decrypt(threePagePdf, 'any'),
        throwsArgumentError,
      );
    });

    testWidgets('Hub and screen title renamed; Protect validates matching passwords; Compress reports size result', (
      tester,
    ) async {
      await tester.pumpWidget(const MaterialApp(home: PdfToolsScreen()));
      expect(find.text('Compress & Secure and Unlock'), findsOneWidget);

      FilePicker.platform = _TestPicker([
        PlatformFile(
          name: 'three.pdf',
          size: threePagePdfSize,
          path: threePagePdf.path,
        ),
      ]);
      await tester.pumpWidget(const MaterialApp(home: CompressSecureScreen()));
      expect(find.text('Compress & Secure and Unlock'), findsOneWidget);

      // Compress reports before/after status.
      await tester.tap(find.text('Pick'));
      await _waitFor(
        tester,
        () => find.text('three.pdf').evaluate().isNotEmpty,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Compress'));
      await _waitFor(
        tester,
        () =>
            find.textContaining('Already optimal').evaluate().isNotEmpty ||
            find.textContaining('Compressed (').evaluate().isNotEmpty,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // Protect rejects mismatched passwords.
      await tester.tap(find.text('Protect'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pick'));
      await _waitFor(
        tester,
        () => find.text('three.pdf').evaluate().isNotEmpty,
      );
      await tester.enterText(find.byType(TextField).at(0), 'abc123');
      await tester.enterText(find.byType(TextField).at(1), 'abc124');
      await tester.tap(find.widgetWithText(FilledButton, 'Protect'));
      await tester.pump();
      expect(find.text('Passwords do not match'), findsOneWidget);

      // Switching tabs keeps state alive (Compress still has three.pdf selected).
      await tester.tap(find.text('Compress'));
      await tester.pumpAndSettle();
      expect(find.text('three.pdf'), findsOneWidget);

      // Unlock tab shows a helpful message (not "Unlock it first.") when blank on a locked PDF.
      final locked = (await tester.runAsync(
        () => PdfService.instance.encrypt(threePagePdf, 'secret'),
      ))!;
      final lockedSize = (await tester.runAsync(() => locked.length()))!;
      FilePicker.platform = _TestPicker([
        PlatformFile(
          name: 'locked.pdf',
          size: lockedSize,
          path: locked.path,
        ),
      ]);
      await tester.tap(find.text('Unlock'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pick'));
      await _waitFor(
        tester,
        () => find.text(locked.uri.pathSegments.last).evaluate().isNotEmpty,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Remove password'));
      await _waitFor(
        tester,
        () => find
            .text('Enter the password to unlock this PDF.')
            .evaluate()
            .isNotEmpty,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Phase 5: Text Editor', () {
    test('detectPageLines finds stacked, mixed-case, and punctuation text cleanly', () async {
      final f = File('${temp.path}/tricky.pdf');
      final doc = pw.Document();
      doc.addPage(
        pw.Page(
          pageFormat: pdf_lib.PdfPageFormat.a4,
          build: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text('Alpha'),
              pw.Text('alpha'),
              pw.Text('ALPHA'),
              pw.Text("C++ a.b don't 100%"),
              pw.Text('item1 item1.'),
            ],
          ),
        ),
      );
      await f.writeAsBytes(await doc.save());

      final runs = await PdfService.instance.detectPageLines(f, 0);
      final texts = runs.map((r) => r.text).toList();
      expect(texts, containsAll(['Alpha', 'alpha', 'ALPHA', 'C++', 'a.b', "don't", '100%', 'item1', 'item1.']));
    });

    test('rotated PDFs (0/90/180/270) align tap targets and replace text right over original glyphs', () async {
      final hasPoppler = await () async {
        try {
          return (await Process.run('pdftoppm', ['-v'])).exitCode == 0;
        } on ProcessException {
          return false;
        }
      }();
      if (!hasPoppler) {
        markTestSkipped('Requires pdftoppm (Poppler).');
        return;
      }

      final base = File('${temp.path}/rot_base.pdf');
      final doc = pw.Document();
      doc.addPage(
        pw.Page(
          pageFormat: pdf_lib.PdfPageFormat.a4,
          build: (_) => pw.Positioned(
            left: 100,
            top: 100,
            child: pw.Text(
              'HelloWorld',
              style: const pw.TextStyle(fontSize: 24),
            ),
          ),
        ),
      );
      await base.writeAsBytes(await doc.save());

      Future<({int minX, int minY, int maxX, int maxY, int count})> findBox(
        File pdfFile,
        String tag,
        bool Function(int r, int g, int b) match,
      ) async {
        final prefix = '${temp.path}/$tag';
        final res = await Process.run('pdftoppm', [
          '-f',
          '1',
          '-singlefile',
          '-r',
          '72',
          '-png',
          pdfFile.path,
          prefix,
        ]);
        expect(res.exitCode, 0, reason: res.stderr.toString());
        final bytes = await File('$prefix.png').readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        final img = (await codec.getNextFrame()).image;
        codec.dispose();
        final data = (await img.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!.buffer.asUint8List();
        var minX = img.width, maxX = -1, minY = img.height, maxY = -1, count = 0;
        for (var y = 0; y < img.height; y++) {
          for (var x = 0; x < img.width; x++) {
            final i = (y * img.width + x) * 4;
            if (match(data[i], data[i + 1], data[i + 2])) {
              count++;
              if (x < minX) minX = x;
              if (x > maxX) maxX = x;
              if (y < minY) minY = y;
              if (y > maxY) maxY = y;
            }
          }
        }
        img.dispose();
        return (minX: minX, minY: minY, maxX: maxX, maxY: maxY, count: count);
      }

      for (final deg in [0, 90, 180, 270]) {
        final rot = await PdfService.instance.organize(
          base,
          pages: [0],
          rotations: deg == 0 ? {} : {0: deg},
        );
        final info = (await PdfService.instance.pageInfos(rot)).first;
        final runs = await PdfService.instance.detectPageLines(rot, 0);
        expect(runs, isNotEmpty, reason: 'rotation $deg');
        final mapped = PdfService.mapRectToUpright(runs.first.rect, info);
        final orig = await findBox(
          rot,
          'orig_$deg',
          (r, g, b) => r < 100 && g < 100 && b < 100,
        );
        expect(orig.count, greaterThan(50), reason: 'rotation $deg');
        // Upright mapped box must cover the actual rendered text closely
        // (allowing font ascender/descender box padding inside the 24pt em-box).
        expect(mapped.left, lessThanOrEqualTo(orig.minX + 3), reason: 'rot $deg left');
        expect(mapped.left + mapped.width, greaterThanOrEqualTo(orig.maxX - 3), reason: 'rot $deg right');
        expect(mapped.top, lessThanOrEqualTo(orig.minY + 3), reason: 'rot $deg top');
        expect(mapped.top + mapped.height, greaterThanOrEqualTo(orig.maxY - 3), reason: 'rot $deg bottom');
        expect(mapped.width, closeTo(orig.maxX - orig.minX, 12), reason: 'rot $deg w');
        expect(mapped.height, closeTo(orig.maxY - orig.minY, 12), reason: 'rot $deg h');

        // Replacement green patch must land right on top of the original glyphs.
        final edited = await PdfService.instance.replaceTextMatches(
          rot,
          [runs.first],
          'NEW',
          background: const Color(0xFF00FF00),
          foreground: const Color(0xFFFF0000),
        );
        final patch = await findBox(
          edited,
          'patch_$deg',
          (r, g, b) => g > 180 && r < 80 && b < 80,
        );
        expect(patch.count, greaterThan(100), reason: 'rotation $deg patch');
        expect(patch.minX, lessThanOrEqualTo(orig.minX + 3), reason: 'rot $deg patch left');
        expect(patch.maxX, greaterThanOrEqualTo(orig.maxX - 3), reason: 'rot $deg patch right');
        expect(patch.minY, lessThanOrEqualTo(orig.minY + 3), reason: 'rot $deg patch top');
        expect(patch.maxY, greaterThanOrEqualTo(orig.maxY - 3), reason: 'rot $deg patch bottom');
      }
    });

    testWidgets(
      'AppBar stays readable on 360px phone, short text allows adding text to its right, and empty edit removes element',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        FilePicker.platform = _TestPicker([
          PlatformFile(
            name: 'very_long_document_name.pdf',
            size: threePagePdfSize,
            path: threePagePdf.path,
          ),
        ]);
        await tester.pumpWidget(const MaterialApp(home: TextEditorScreen()));
        await tester.tap(find.text('Pick PDF'));
        await _waitFor(
          tester,
          () => find.byType(Image).evaluate().isNotEmpty,
        );

        // Title must have usable room even on a 360px phone.
        expect(tester.getRect(find.text('PDF Editor')).width, greaterThan(70));

        // Add short text on left side.
        await tester.tap(find.text('Add Text'));
        await tester.pump();
        final page = tester.getRect(find.byType(Image));
        await tester.tapAt(Offset(page.left + 30, page.top + 100));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'Hi');
        await tester.tap(find.text('Apply Text'));
        await tester.pumpAndSettle();
        expect(find.text('Hi'), findsOneWidget);

        // Tapping far right on the SAME row must open Add New Text (not select 'Hi').
        await tester.tapAt(Offset(page.left + 260, page.top + 100));
        await tester.pumpAndSettle();
        expect(find.text('Add New Text'), findsOneWidget);
        await tester.enterText(find.byType(TextField).first, 'Right');
        await tester.tap(find.text('Apply Text'));
        await tester.pumpAndSettle();
        expect(find.text('Right'), findsOneWidget);

        // Clearing an added text element removes it cleanly instead of keeping a ghost.
        await tester.tap(find.byTooltip('Edit Text Content & Styles'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, '   ');
        await tester.tap(find.text('Apply Text'));
        await tester.pumpAndSettle();
        expect(find.text('Right'), findsNothing);
        expect(find.text('Hi'), findsOneWidget);

        // Tapping once in Box Fill mode without dragging must not record an invisible rect.
        await tester.tap(find.text('Paint / Erase'));
        await tester.pump();
        await tester.tap(find.text('Box Fill'));
        await tester.pump();
        await tester.tapAt(Offset(page.left + 150, page.top + 250));
        await tester.pump();
        // Undo must jump directly back to restoring 'Right', NOT a phantom 0x0 box.
        await tester.tap(find.byTooltip('Undo last edit'));
        await tester.pump();
        expect(find.text('Right'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    test('offset MediaBox PDF stamps replacement directly over original ink', () async {
      final hasPoppler = await () async {
        try {
          return (await Process.run('pdftoppm', ['-v'])).exitCode == 0;
        } on ProcessException {
          return false;
        }
      }();
      if (!hasPoppler) {
        markTestSkipped('Requires pdftoppm (Poppler).');
        return;
      }
      final off = File('${temp.path}/offset.pdf');
      await off.writeAsString('''%PDF-1.4
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [100 200 700 1000] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >> endobj
4 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj
5 0 obj << /Length 44 >> stream
BT /F1 20 Tf 150 900 Td (OffsetText) Tj ET
endstream endobj
xref
0 6
0000000000 65535 f 
0000000009 00000 n 
0000000058 00000 n 
0000000115 00000 n 
0000000248 00000 n 
0000000318 00000 n 
trailer << /Size 6 /Root 1 0 R >>
startxref
412
%%EOF
''');
      final runs = await PdfService.instance.detectPageLines(off, 0);
      expect(runs, isNotEmpty);
      final edited = await PdfService.instance.replaceTextMatches(
        off,
        [runs.first],
        'NEW',
        background: const Color(0xFF00FF00),
        foreground: const Color(0xFFFF0000),
      );
      final res = await Process.run('pdftoppm', [
        '-f',
        '1',
        '-singlefile',
        '-r',
        '72',
        '-png',
        edited.path,
        '${temp.path}/offset_out',
      ]);
      expect(res.exitCode, 0, reason: res.stderr.toString());
      final bytes = await File('${temp.path}/offset_out.png').readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final img = (await codec.getNextFrame()).image;
      codec.dispose();
      final data = (await img.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!.buffer.asUint8List();
      var minX = img.width, minY = img.height, maxX = -1, maxY = -1, count = 0;
      for (var y = 0; y < img.height; y++) {
        for (var x = 0; x < img.width; x++) {
          final i = (y * img.width + x) * 4;
          if (data[i + 1] > 180 && data[i] < 80 && data[i + 2] < 80) {
            count++;
            if (x < minX) minX = x;
            if (x > maxX) maxX = x;
            if (y < minY) minY = y;
            if (y > maxY) maxY = y;
          }
        }
      }
      img.dispose();
      // Original black ink sits at (51,85)-(141,99) inside the [100 200 700 1000] MediaBox.
      expect(count, greaterThan(100));
      expect(minX, lessThanOrEqualTo(54));
      expect(maxX, greaterThanOrEqualTo(138));
      expect(minY, lessThanOrEqualTo(88));
      expect(maxY, greaterThanOrEqualTo(96));
    });

    testWidgets(
      'short text handles do not overlap and multiline text hit box allows adding text to its right',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        FilePicker.platform = _TestPicker([
          PlatformFile(
            name: 'three.pdf',
            size: threePagePdfSize,
            path: threePagePdf.path,
          ),
        ]);
        await tester.pumpWidget(const MaterialApp(home: TextEditorScreen()));
        await tester.tap(find.text('Pick PDF'));
        await _waitFor(
          tester,
          () => find.byType(Image).evaluate().isNotEmpty,
        );

        await tester.tap(find.text('Add Text'));
        await tester.pump();
        final page = tester.getRect(find.byType(Image));
        await tester.tapAt(Offset(page.left + 40, page.top + 200));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'I');
        await tester.tap(find.text('Apply Text'));
        await tester.pumpAndSettle();

        final dots = find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).shape == BoxShape.circle &&
              ((w.decoration! as BoxDecoration).color ==
                      const Color(0xFF1976D2) ||
                  (w.decoration! as BoxDecoration).color ==
                      const Color(0xFFD32F2F) ||
                  (w.decoration! as BoxDecoration).color ==
                      const Color(0xFF388E3C)),
        );
        final rects = dots
            .evaluate()
            .map(
              (e) =>
                  (e.renderObject! as RenderBox).localToGlobal(Offset.zero) &
                  (e.renderObject! as RenderBox).size,
            )
            .toList();
        expect(rects.length, 3);
        expect(rects[0].overlaps(rects[1]), isFalse);
        expect(rects[1].overlaps(rects[2]), isFalse);
        expect(rects[0].overlaps(rects[2]), isFalse);

        // Multi-line text must not block tapping to the right of line 1.
        await tester.tapAt(Offset(page.left + 40, page.top + 380));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField).first,
          '1234567890\n1234567890\n1234567890\n1234567890',
        );
        await tester.tap(find.text('Apply Text'));
        await tester.pumpAndSettle();
        await tester.tapAt(Offset(page.left + 260, page.top + 380));
        await tester.pumpAndSettle();
        expect(find.text('Add New Text'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
