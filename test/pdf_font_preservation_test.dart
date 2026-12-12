import 'dart:io';
import 'dart:ui' as ui;

import 'package:campus_vault/features/pdf_tools/pdf_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printing/printing.dart';
import 'package:printing/src/interface.dart';

// Poppler is an independent reader of the real output files. It does not
// replace the need to test Android's PdfRenderer on an actual device.
class _PopplerRasterPlatform extends PrintingPlatform {
  _PopplerRasterPlatform(this.render);

  final Future<Uint8List> Function(Uint8List bytes, int page, double dpi)
  render;
  final inputs = <Uint8List>[];

  @override
  Future<PrintingInfo> info() async => const PrintingInfo(canRaster: true);

  @override
  Stream<PdfRaster> raster(
    Uint8List document,
    List<int>? pages,
    double dpi,
  ) async* {
    inputs.add(document);
    for (final page in pages!) {
      final codec = await ui.instantiateImageCodec(
        await render(document, page, dpi),
      );
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      try {
        final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        yield PdfRaster(image.width, image.height, rgba!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final source = File('test/fixtures/pdf/multilingual.pdf');
  final service = PdfService.instance;
  late Directory temp;
  late PrintingPlatform originalPlatform;
  var sequence = 0;
  late bool hasPoppler;

  setUpAll(() async {
    try {
      hasPoppler = (await Process.run('pdftoppm', ['-v'])).exitCode == 0;
    } on ProcessException {
      hasPoppler = false;
    }
  });

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('pdf_font_preservation_');
    originalPlatform = PrintingPlatform.instance;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => temp.path,
        );
  });

  tearDown(() async {
    PrintingPlatform.instance = originalPlatform;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await temp.delete(recursive: true);
  });

  bool requirePoppler() {
    if (hasPoppler) return true;
    markTestSkipped(
      'Independent font/pixel checks require pdftoppm (Poppler).',
    );
    return false;
  }

  Future<Uint8List> raster(File file, int page, {double dpi = 108}) async {
    final prefix = '${temp.path}/render_${sequence++}';
    final result = await Process.run('pdftoppm', [
      '-f',
      '${page + 1}',
      '-singlefile',
      '-r',
      '$dpi',
      '-png',
      file.path,
      prefix,
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    return File('$prefix.png').readAsBytes();
  }

  Future<Uint8List> pixels(Uint8List png) async {
    final codec = await ui.instantiateImageCodec(png);
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    try {
      return (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  Future<void> expectPages(File output, List<int> sourcePages) async {
    expect(await service.pageCount(output), sourcePages.length);
    for (var i = 0; i < sourcePages.length; i++) {
      final expected = await pixels(await raster(source, sourcePages[i]));
      final actual = await pixels(await raster(output, i));
      expect(
        actual,
        orderedEquals(expected),
        reason: 'Embedded glyphs changed on output page ${i + 1}',
      );
    }
  }

  _PopplerRasterPlatform usePoppler() {
    final platform = _PopplerRasterPlatform((bytes, page, dpi) async {
      final file = File('${temp.path}/platform_${sequence++}.pdf');
      await file.writeAsBytes(bytes);
      return raster(file, page, dpi: dpi);
    });
    PrintingPlatform.instance = platform;
    return platform;
  }

  test('embedded multilingual fonts open and text can be detected', () async {
    expect(await service.pageCount(source), 4);
    final text = await service.extractText(source);
    expect(text, contains('Café'));
    expect(text, contains('Привет'));
    for (var page = 0; page < 4; page++) {
      expect(await service.detectPageLines(source, page), isNotEmpty);
    }
  });

  test(
    'preview and PNG export pass embedded fonts intact to the renderer',
    () async {
      if (!requirePoppler()) return;
      final platform = usePoppler();
      final original = await source.readAsBytes();
      final preview = await service.renderPage(source, 1, maxSize: 900);
      expect(platform.inputs.single, orderedEquals(original));
      expect(
        await pixels(preview),
        orderedEquals(await pixels(await raster(source, 1))),
      );
      final outputs = await service.pdfToImages(source, maxSize: 900);
      expect(outputs.length, 4);
      expect(platform.inputs.last, orderedEquals(original));
      for (var i = 0; i < 4; i++) {
        expect(
          await pixels(await outputs[i].readAsBytes()),
          orderedEquals(await pixels(await raster(source, i))),
        );
      }
    },
  );

  test('merge preserves embedded multilingual glyphs on every page', () async {
    if (!requirePoppler()) return;
    await expectPages(await service.merge([source, source]), [
      0,
      1,
      2,
      3,
      0,
      1,
      2,
      3,
    ]);
  });

  test('split preserves embedded multilingual glyphs', () async {
    if (!requirePoppler()) return;
    final outputs = await service.splitEvery(source, 3);
    expect(outputs.length, 2);
    await expectPages(outputs[0], [0, 1, 2]);
    await expectPages(outputs[1], [3]);
  });

  test(
    'extract and organize preserve embedded fonts when deleting and reordering',
    () async {
      if (!requirePoppler()) return;
      await expectPages(await service.extractPages(source, [3, 1]), [3, 1]);
      await expectPages(await service.organize(source, pages: [2, 0, 3]), [
        2,
        0,
        3,
      ]);
    },
  );

  test('compression preserves embedded multilingual glyphs', () async {
    if (!requirePoppler()) return;
    final output = await service.compress(source);
    expect(await output.length(), lessThanOrEqualTo(await source.length()));
    await expectPages(output, [0, 1, 2, 3]);
  });

  test(
    'protect, unlock and password preview preserve embedded fonts',
    () async {
      if (!requirePoppler()) return;
      final encrypted = await service.encrypt(source, 'font-check');
      final before = await encrypted.readAsBytes();
      usePoppler();
      for (var i = 0; i < 4; i++) {
        final preview = await service.renderPage(
          encrypted,
          i,
          maxSize: 900,
          password: 'font-check',
        );
        expect(
          await pixels(preview),
          orderedEquals(await pixels(await raster(source, i))),
        );
      }
      expect(await encrypted.readAsBytes(), orderedEquals(before));
      await expectPages(await service.decrypt(encrypted, 'font-check'), [
        0,
        1,
        2,
        3,
      ]);
    },
  );

  test(
    'scanned pages open and render without requiring editable text',
    () async {
      if (!requirePoppler()) return;
      final image = File('${temp.path}/scan.png');
      await image.writeAsBytes(await raster(source, 1));
      final scan = await service.imagesToPdf([image]);
      expect(await service.pageCount(scan), 1);
      expect((await service.extractText(scan)).trim(), isEmpty);
      expect(await service.detectPageLines(scan, 0), isEmpty);
      usePoppler();
      expect(await service.renderPage(scan, 0, maxSize: 900), isNotEmpty);
    },
  );
}
