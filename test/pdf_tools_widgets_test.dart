import 'dart:async';
import 'dart:io';

import 'package:campus_vault/features/pdf_tools/tools/convert_screen.dart';
import 'package:campus_vault/features/pdf_tools/tools/merge_split_screen.dart';
import 'package:campus_vault/features/pdf_tools/tools/text_editor_screen.dart';
import 'package:campus_vault/features/pdf_tools/pdf_service.dart';
import 'package:campus_vault/features/pdf_tools/widgets/pdf_busy.dart';
import 'package:campus_vault/features/pdf_tools/widgets/pdf_result.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'dart:ui' as ui;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_manipulator/pdf_manipulator.dart' show SearchResult;
import 'package:flutter_test/flutter_test.dart';

class _Picker extends FilePicker {
  final result = Completer<FilePickerResult?>();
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
  }) => result.future;
}

void main() {
  testWidgets('PDF task blocks system back and closes only its own dialog', (
    tester,
  ) async {
    final key = GlobalKey<NavigatorState>();
    final done = Completer<int>();
    int? result;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: key,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await runPdfTask(context, () => done.future);
              },
              child: const Text('Start'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Start'));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Working…'), findsOneWidget);
    key.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Another screen')),
      ),
    );
    await tester.pumpAndSettle();
    done.complete(42);
    await tester.pumpAndSettle();
    expect(result, 42);
    expect(find.text('Another screen'), findsOneWidget);
    key.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('Start'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large result sets scroll without overflowing', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showPdfResult(
                context,
                files: [for (var i = 0; i < 100; i++) File('/tmp/page_$i.png')],
                title: '100 pages rendered and ready to save or share',
              ),
              child: const Text('Results'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Results'));
    await tester.pumpAndSettle();
    expect(find.text('Save / Share 100 files'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('page_99.png'),
      500,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('page_99.png'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('repeated PDF inputs have unique reorderable rows', (
    tester,
  ) async {
    final picker = _Picker();
    FilePicker.platform = picker;
    picker.result.complete(
      FilePickerResult([
        PlatformFile(name: 'same.pdf', size: 10, path: '/tmp/same.pdf'),
        PlatformFile(name: 'same.pdf', size: 10, path: '/tmp/same.pdf'),
      ]),
    );
    await tester.pumpWidget(const MaterialApp(home: MergeSplitScreen()));
    await tester.tap(find.text('Add PDFs'));
    await tester.pumpAndSettle();
    expect(find.text('same.pdf'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('returning from picker after screen disposal is safe', (
    tester,
  ) async {
    final picker = _Picker();
    FilePicker.platform = picker;
    await tester.pumpWidget(const MaterialApp(home: ConvertScreen()));
    await tester.tap(find.text('Add images'));
    await tester.pump();
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Text('Closed'))),
    );
    picker.result.complete(
      FilePickerResult([
        PlatformFile(
          name: 'photo.png',
          size: 1,
          path: '/tmp/photo.png',
          bytes: Uint8List(1),
        ),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('Closed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  group('editor interactions', () {
    late Directory temp;
    late File source;
    late List<SearchResult> lines;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('pdf_editor_widget_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('net.nfet.printing'),
            (_) async => {'canRaster': false},
          );
      final doc = pw.Document();
      doc.addPage(pw.Page(build: (_) => pw.Text('Editable original text')));
      source = File('${temp.path}/source.pdf');
      await source.writeAsBytes(await doc.save());
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => temp.path,
          );
      lines = await PdfService.instance.detectPageLines(source, 0);
      final picker = _Picker();
      picker.result.complete(
        FilePickerResult([
          PlatformFile(
            name: 'source.pdf',
            size: await source.length(),
            path: source.path,
          ),
        ]),
      );
      FilePicker.platform = picker;
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
      await temp.delete(recursive: true);
    });

    Future<void> openEditor(
      WidgetTester tester, {
      GlobalKey? repaintKey,
    }) async {
      tester.view.physicalSize = const Size(400, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: repaintKey,
            child: const TextEditorScreen(),
          ),
        ),
      );
      await tester.tap(find.text('Pick PDF'));
      for (var i = 0; i < 200 && find.byType(Image).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.byType(Image), findsOneWidget);
      await tester.pumpAndSettle();
    }

    testWidgets(
      'text remains tappable through drawing layer and formatting dialog fits phone',
      (tester) async {
        await openEditor(tester);
        final info = (await tester.runAsync(
          () => PdfService.instance.pageInfos(source),
        ))!.first;
        final box = PdfService.mapRectToUpright(lines.first.rect, info);
        final page = tester.getRect(find.byType(Image));
        await tester.tapAt(
          Offset(
            page.left +
                (box.left + box.width / 2) / info.effectiveWidth * page.width,
            page.top +
                (box.top + box.height / 2) / info.effectiveHeight * page.height,
          ),
        );
        for (
          var i = 0;
          i < 100 && find.text('Edit Text').evaluate().length < 2;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pumpAndSettle();
        expect(find.text('Apply Text'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
      await tester.pump();
      for (var i = 0; i < 300 && !ready(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(ready(), isTrue, reason: 'PDF operation did not finish');
      await tester.pumpAndSettle();
    }

    Future<void> editOriginal(WidgetTester tester) async {
      final info = (await tester.runAsync(
        () => PdfService.instance.pageInfos(source),
      ))!.first;
      final box = PdfService.mapRectToUpright(lines.first.rect, info);
      final page = tester.getRect(find.byType(Image));
      await tester.tapAt(
        Offset(
          page.left +
              (box.left + box.width / 2) / info.effectiveWidth * page.width,
          page.top +
              (box.top + box.height / 2) / info.effectiveHeight * page.height,
        ),
      );
      await waitFor(
        tester,
        () => find.text('Apply Text').evaluate().isNotEmpty,
      );
    }

    testWidgets(
      'reopening replaced text retains content and formatting through undo and redo',
      (tester) async {
        await openEditor(tester);
        await editOriginal(tester);
        await tester.enterText(find.byType(TextField).first, 'Changed wording');
        final bold = find.widgetWithText(FilterChip, 'Bold');
        if (!tester.widget<FilterChip>(bold).selected) await tester.tap(bold);
        final slider = tester.widget<Slider>(find.byType(Slider));
        slider.onChanged!(.5);
        await tester.pump();
        await tester.tap(find.text('Apply Text'));
        await waitFor(
          tester,
          () =>
              find.byType(LinearProgressIndicator).evaluate().isEmpty &&
              find.byType(Image).evaluate().isNotEmpty,
        );
        await editOriginal(tester);
        expect(
          tester
              .widget<TextField>(find.byType(TextField).first)
              .controller!
              .text,
          'Changed wording',
        );
        expect(
          tester
              .widget<FilterChip>(find.widgetWithText(FilterChip, 'Bold'))
              .selected,
          isTrue,
        );
        expect(tester.widget<Slider>(find.byType(Slider)).value, .5);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Undo last edit'));
        await waitFor(tester, () => find.byType(Image).evaluate().isNotEmpty);
        await editOriginal(tester);
        expect(
          tester
              .widget<TextField>(find.byType(TextField).first)
              .controller!
              .text,
          lines.first.text,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Redo edit'));
        await waitFor(tester, () => find.byType(Image).evaluate().isNotEmpty);
        await editOriginal(tester);
        expect(
          tester
              .widget<TextField>(find.byType(TextField).first)
              .controller!
              .text,
          'Changed wording',
        );
        expect(tester.takeException(), isNull);
      },
    );

    Future<void> chooseColor(
      WidgetTester tester,
      String tooltip,
      Color color,
    ) async {
      await tester.tap(find.byTooltip(tooltip));
      await tester.pumpAndSettle();
      final swatch = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.decoration is BoxDecoration &&
              (widget.decoration! as BoxDecoration).color == color,
        ),
      );
      await tester.tap(swatch);
      await tester.pumpAndSettle();
    }

    testWidgets('exported faded text and background match the preview pixels', (
      tester,
    ) async {
      final hasRasterizer = await tester.runAsync(() async {
        try {
          return (await Process.run('pdftoppm', ['-v'])).exitCode == 0;
        } on ProcessException {
          return false;
        }
      });
      if (hasRasterizer != true) {
        markTestSkipped('Independent PDF pixel verification requires Poppler.');
        return;
      }
      final key = GlobalKey();
      await openEditor(tester, repaintKey: key);
      await tester.tap(find.text('Add Text'));
      await tester.pump();
      await tester.tapAt(tester.getRect(find.byType(Image)).center);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'MMMMMMMM');
      await chooseColor(tester, 'Text Color', const Color(0xFF1E88E5));
      await chooseColor(tester, 'Background Fill', const Color(0xFFE53935));
      tester.widget<Slider>(find.byType(Slider)).onChanged!(.5);
      await tester.pump();
      await tester.tap(find.text('Apply Text'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit Text'));
      await tester.pumpAndSettle();
      final page = tester.getRect(find.byType(Image));
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final preview = (await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          return (await image.toByteData(
            format: ui.ImageByteFormat.png,
          ))!.buffer.asUint8List();
        } finally {
          image.dispose();
        }
      }))!;
      await tester.tap(find.byTooltip('Export PDF'));
      await waitFor(tester, () => find.text('PDF ready').evaluate().isNotEmpty);
      final exported = (await tester.runAsync(
        () async => await Directory(
          '${temp.path}/pdf_tools',
        ).list().where((f) => f.path.endsWith('.pdf')).cast<File>().toList(),
      ))!.single;
      final rendered = (await tester.runAsync(() async {
        final result = await Process.run('pdftoppm', [
          '-f',
          '1',
          '-singlefile',
          '-scale-to',
          '1600',
          '-png',
          exported.path,
          '${temp.path}/verified',
        ]);
        expect(result.exitCode, 0, reason: result.stderr.toString());
        return File('${temp.path}/verified.png').readAsBytes();
      }))!;
      final points = [
        const Offset(3, 3),
        const Offset(6, 6),
        const Offset(10, 6),
      ];
      for (final offset in points) {
        final local = Offset(page.width / 2, page.height / 2) + offset;
        final expected = (await tester.runAsync(
          () => PdfService.sampleColorAtPoint(
            preview,
            page.topLeft + local,
            boundary.size,
          ),
        ))!;
        final actual = (await tester.runAsync(
          () => PdfService.sampleColorAtPoint(rendered, local, page.size),
        ))!;
        expect(actual.r, closeTo(expected.r, .09));
        expect(actual.g, closeTo(expected.g, .09));
        expect(actual.b, closeTo(expected.b, .09));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'mixed text and paint edits undo and redo in chronological order',
      (tester) async {
        await openEditor(tester);
        await tester.tap(find.text('Add Text'));
        await tester.pump();
        await tester.tapAt(tester.getRect(find.byType(Image)).center);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'Added text');
        await tester.tap(find.text('Apply Text'));
        await tester.pumpAndSettle();
        expect(find.text('Added text'), findsOneWidget);
        await tester.tap(find.text('Paint / Erase'));
        await tester.pump();
        final page = tester.getRect(find.byType(Image));
        await tester.dragFrom(
          page.topLeft + const Offset(25, 50),
          const Offset(50, 30),
        );
        await tester.pump();
        await tester.tap(find.byTooltip('Undo last edit'));
        await tester.pump();
        expect(find.text('Added text'), findsOneWidget);
        await tester.tap(find.byTooltip('Undo last edit'));
        await tester.pump();
        expect(find.text('Added text'), findsNothing);
        await tester.tap(find.byTooltip('Redo edit'));
        await tester.pump();
        expect(find.text('Added text'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
