import 'dart:io';
import 'dart:ui' as ui;

import 'package:campus_vault/features/pdf_tools/pdf_service.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import 'package:printing/printing.dart';
import 'package:printing/src/interface.dart';

class _RasterPlatform extends PrintingPlatform {
  final requests = <({Uint8List bytes, List<int>? pages, double dpi})>[];

  @override
  Future<PrintingInfo> info() async => const PrintingInfo(canRaster: true);

  @override
  Stream<PdfRaster> raster(
    Uint8List document,
    List<int>? pages,
    double dpi,
  ) async* {
    requests.add((bytes: document, pages: pages, dpi: dpi));
    for (final _ in pages ?? [0]) {
      yield PdfRaster(1, 1, Uint8List.fromList([255, 0, 0, 255]));
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = PdfService.instance;
  late Directory temp;
  late File source;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('pdf_tools_regression_');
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
          pageFormat: PdfPageFormat(300 + i * 20, 500),
          build: (_) => pw.Column(
            children: [
              pw.Text('Original page $i'),
              pw.Text('a cat catalog (value) [123]'),
            ],
          ),
        ),
      );
    }
    source = File('${temp.path}/source.pdf');
    await source.writeAsBytes(await doc.save());
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await temp.delete(recursive: true);
  });

  Future<List<String>> texts(File file) async {
    final doc = sf.PdfDocument(inputBytes: await file.readAsBytes());
    try {
      return [
        for (var i = 0; i < doc.pages.count; i++)
          sf.PdfTextExtractor(doc)
              .extractText(startPageIndex: i, endPageIndex: i)
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim(),
      ];
    } finally {
      doc.dispose();
    }
  }

  test('merge accepts repeated inputs and preserves all pages', () async {
    final output = await service.merge([source, source]);
    final pages = await texts(output);
    expect(pages.length, 6);
    for (var i = 0; i < 6; i++) {
      expect(pages[i], contains('Original page ${i % 3 + 1}'));
    }
  });

  test(
    'organize preserves order, page dimensions, and accumulated rotation',
    () async {
      final rotated = await service.organize(
        source,
        pages: [0, 1, 2],
        rotations: {2: 90},
      );
      final output = await service.organize(
        rotated,
        pages: [2, 0],
        rotations: {2: 90, 0: -90},
      );
      final info = await service.pageInfos(output);
      expect(info.length, 2);
      expect(info[0].rotation, 180);
      expect(info[1].rotation, 270);
      expect(info[0].width, closeTo(360, .1));
      final pages = await texts(output);
      expect(pages[0], contains('Original page 3'));
      expect(pages[1], contains('Original page 1'));
    },
  );

  test('split preserves content and final short chunk', () async {
    final outputs = await service.splitEvery(source, 2);
    expect(outputs.length, 2);
    expect(await service.pageCount(outputs[0]), 2);
    expect(await service.pageCount(outputs[1]), 1);
    expect((await texts(outputs[1])).single, contains('Original page 3'));
    expect(await source.exists(), isTrue);
  });

  test(
    'extract keeps requested order and rejects invalid selections cleanly',
    () async {
      final output = await service.extractPages(source, [2, 0]);
      final pages = await texts(output);
      expect(pages[0], contains('Original page 3'));
      expect(pages[1], contains('Original page 1'));
      final before = await Directory('${temp.path}/pdf_tools').list().length;
      for (final selection in <List<int>>[
        [],
        [-1],
        [3],
        [0, 0],
      ]) {
        await expectLater(
          service.extractPages(source, selection),
          throwsArgumentError,
        );
      }
      expect(await Directory('${temp.path}/pdf_tools').list().length, before);
      await expectLater(service.splitEvery(source, 0), throwsArgumentError);
    },
  );

  test('concurrent outputs get distinct paths', () async {
    final outputs = await Future.wait([
      service.extractPages(source, [0]),
      service.extractPages(source, [1]),
    ]);
    expect(outputs.map((f) => f.path).toSet().length, 2);
    expect((await texts(outputs[0])).single, contains('Original page 1'));
    expect((await texts(outputs[1])).single, contains('Original page 2'));
  });

  test('compression preserves text and never increases output size', () async {
    final output = await service.compress(source);
    expect(await output.length(), lessThanOrEqualTo(await source.length()));
    expect(await texts(output), await texts(source));
  });

  test(
    'detect text runs does not consume substring matches as separate words',
    () async {
      final runs = await service.detectPageLines(source, 0);
      expect(runs, isNotEmpty);
      final detected = runs.map((r) => r.text).join(' ');
      expect(detected, contains('Original page 1'));
      expect(detected, contains('a cat catalog'));
      expect(detected, contains('(value)'));
      expect(detected, contains('[123]'));
    },
  );

  test('PNG conversion produces valid images and PDF pages in order', () async {
    final outputs = await service.pdfToImages(source, maxSize: 240);
    expect(outputs.length, 3);
    for (final file in outputs) {
      final bytes = await file.readAsBytes();
      expect(bytes.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    }
    final output = await service.imagesToPdf(outputs);
    expect(await service.pageCount(output), 3);
  });

  test(
    'replacement uses supplied colors, supports empty text and long text',
    () async {
      final runs = await service.detectPageLines(source, 0);
      final output = await service.replaceTextMatches(
        source,
        [runs.first],
        '',
        background: const Color(0xFF00FF00),
      );
      expect(await service.pageCount(output), 3);
      final rendered = await service.renderPage(output, 0, maxSize: 500);
      final info = (await service.pageInfos(output)).first;
      final (bg, _) = await PdfService.sampleColorsFromPng(
        rendered,
        runs.first.rect,
        info,
      );
      expect(bg.g, greaterThan(.8));
      final longOutput = await service.replaceTextMatches(
        output,
        [runs.first],
        'Long replacement ' * 30,
        fontSize: 120,
        foreground: const Color(0xFFFF0000),
        background: const Color(0xFFFFFFFF),
      );
      expect(await service.pageCount(longOutput), 3);
    },
  );

  Future<Uint8List> solidPng(int width, int height) async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..color = const Color(0xFFFF0000),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    picture.dispose();
    try {
      return (await image.toByteData(
        format: ui.ImageByteFormat.png,
      ))!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  test(
    'image conversion preserves proportions and chooses page orientation',
    () async {
      final wide = File('${temp.path}/wide.png');
      final tall = File('${temp.path}/tall.png');
      await wide.writeAsBytes(await solidPng(200, 100));
      await tall.writeAsBytes(await solidPng(100, 200));
      final output = await service.imagesToPdf([wide, tall]);
      final infos = await service.pageInfos(output);
      expect(infos.length, 2);
      expect(infos[0].effectiveWidth, greaterThan(infos[0].effectiveHeight));
      expect(infos[1].effectiveHeight, greaterThan(infos[1].effectiveWidth));
      final png = await service.renderPage(output, 0, maxSize: 842);
      final size = Size(infos[0].effectiveWidth, infos[0].effectiveHeight);
      final center = await PdfService.sampleColorAtPoint(
        png,
        Offset(size.width / 2, size.height / 2),
        size,
      );
      final top = await PdfService.sampleColorAtPoint(
        png,
        Offset(size.width / 2, size.height * .05),
        size,
      );
      expect(center.r, greaterThan(.95));
      expect(center.g, lessThan(.05));
      expect(top.r, greaterThan(.95));
      expect(top.g, greaterThan(.95));
    },
  );

  Future<int> darkPixels(Uint8List png, PdfRect rect, PdfPageInfo info) async {
    final codec = await ui.instantiateImageCodec(png);
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    try {
      final data = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!.buffer.asUint8List();
      final box = PdfService.mapRectToUpright(rect, info);
      final sx = image.width / info.effectiveWidth;
      final sy = image.height / info.effectiveHeight;
      var dark = 0;
      for (
        var y = (box.top * sy).ceil();
        y < ((box.top + box.height) * sy).floor();
        y++
      ) {
        for (
          var x = (box.left * sx).ceil();
          x < ((box.left + box.width) * sx).floor();
          x++
        ) {
          final i = (y * image.width + x) * 4;
          final alpha = data[i + 3] / 255;
          final redOnWhite = data[i] * alpha + 255 * (1 - alpha);
          if (redOnWhite < 100) dark++;
        }
      }
      return dark;
    } finally {
      image.dispose();
    }
  }

  test(
    'transparent replacement background still covers original glyphs',
    () async {
      final run = (await service.detectPageLines(source, 0)).first;
      final info = (await service.pageInfos(source)).first;
      final before = await darkPixels(
        await service.renderPage(source, 0, maxSize: 1000),
        run.rect,
        info,
      );
      expect(before, greaterThan(10));
      final output = await service.replaceTextMatches(
        source,
        [run],
        '',
        background: const Color(0x00000000),
      );
      final after = await darkPixels(
        await service.renderPage(output, 0, maxSize: 1000),
        run.rect,
        info,
      );
      expect(after, lessThan(before * .1));
    },
  );

  test(
    'platform rasterizer receives requested pages and bounded resolution',
    () async {
      final originalPlatform = PrintingPlatform.instance;
      final renderer = _RasterPlatform();
      PrintingPlatform.instance = renderer;
      addTearDown(() => PrintingPlatform.instance = originalPlatform);
      final png = await service.renderPage(source, 1, maxSize: 400);
      expect(png.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      expect(renderer.requests.single.pages, [1]);
      expect(renderer.requests.single.dpi, closeTo(57.6, .01));
      final images = await service.pdfToImages(source, maxSize: 300);
      expect(images.length, 3);
      expect(renderer.requests.last.pages, [0, 1, 2]);
      expect(renderer.requests.last.dpi, closeTo(43.2, .01));
    },
  );

  test(
    'password-protected rendering unlocks only the in-memory raster input',
    () async {
      final encrypted = await service.encrypt(source, 'secret');
      final originalBytes = await encrypted.readAsBytes();
      final originalPlatform = PrintingPlatform.instance;
      final renderer = _RasterPlatform();
      PrintingPlatform.instance = renderer;
      addTearDown(() => PrintingPlatform.instance = originalPlatform);
      await service.renderPage(encrypted, 0, password: 'secret');
      final unencrypted = sf.PdfDocument(
        inputBytes: renderer.requests.single.bytes,
      );
      try {
        expect(unencrypted.pages.count, 3);
      } finally {
        unencrypted.dispose();
      }
      expect(await encrypted.readAsBytes(), originalBytes);
      await expectLater(
        service.renderPage(encrypted, 0, password: 'wrong'),
        throwsA(isA<PdfWrongPassword>()),
      );
      expect(renderer.requests.length, 1);
    },
  );

  test(
    'coordinate transform maps upright pixels into raw space for every rotation',
    () async {
      for (final rotation in [0, 90, 180, 270]) {
        const rawW = 200.0, rawH = 400.0;
        final info = PdfPageInfo(
          index: 0,
          width: rawW,
          height: rawH,
          rotation: rotation,
        );
        const rect = PdfRect(x: 30, y: 40, width: 50, height: 60);
        final upright = PdfService.mapRectToUpright(rect, info);
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        PdfService.transformUprightToRaw(canvas, rawW, rawH, rotation);
        canvas.drawRect(
          Rect.fromLTWH(
            upright.left,
            upright.top,
            upright.width,
            upright.height,
          ),
          Paint()..color = const Color(0xFFFF0000),
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(200, 400);
        picture.dispose();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        final rgba = Uint8List.view(data!.buffer);
        // Raw top-left rect is x=30, y=300; center is (55, 330).
        expect(rgba[(330 * 200 + 55) * 4], 255, reason: 'rotation $rotation');
        expect(rgba[(10 * 200 + 10) * 4 + 3], 0, reason: 'rotation $rotation');
      }
    },
  );

  test(
    'invalid operations do not corrupt source and engine remains usable',
    () async {
      final original = await source.readAsBytes();
      await expectLater(service.imagesToPdf([]), throwsArgumentError);
      await expectLater(service.merge([source]), throwsArgumentError);
      await expectLater(
        service.compress(source, imageQuality: 0),
        throwsArgumentError,
      );
      await expectLater(service.encrypt(source, ''), throwsArgumentError);
      final corrupt = File('${temp.path}/corrupt.pdf');
      await corrupt.writeAsString('not a PDF');
      await expectLater(
        service.decrypt(corrupt, 'password'),
        throwsA(isA<PdfCorrupted>()),
      );
      expect(await source.readAsBytes(), original);
      expect(await service.pageCount(source), 3);
    },
  );
}
