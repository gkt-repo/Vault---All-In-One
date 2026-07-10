import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' as pw_pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator/io.dart';

import '../../core/vault/picker_guard.dart';

/// Central wrapper over `pdf_manipulator` (page ops, render, extract, secure)
/// plus the `pdf` package (reliable text→PDF pagination). Every UI screen in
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
    final res = await PickerGuard.run(() => FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['pdf'],
        ));
    final path = res?.files.single.path;
    return path == null ? null : File(path);
  }

  /// Pick one or more PDFs (order preserved as returned by the picker).
  Future<List<File>> pickPdfs() async {
    final res = await PickerGuard.run(() => FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['pdf'],
          allowMultiple: true,
        ));
    return res?.files
            .where((f) => f.path != null)
            .map((f) => File(f.path!))
            .toList() ??
        const [];
  }

  /// Pick one or more images (for Images→PDF).
  Future<List<File>> pickImages() async {
    final res = await PickerGuard.run(() => FilePicker.platform.pickFiles(
          type: FileType.image,
          allowMultiple: true,
        ));
    return res?.files
            .where((f) => f.path != null)
            .map((f) => File(f.path!))
            .toList() ??
        const [];
  }

  // ---------------------------------------------------------------- inspect

  /// Number of pages in [pdf]. Throws [PdfPasswordRequired] if encrypted.
  Future<int> pageCount(File pdf, {String? password}) async {
    final doc = await _engine.open(FileSource(pdf), password: password);
    try {
      return doc.pageCount;
    } finally {
      await doc.dispose();
    }
  }

  /// Render page [index] (0-based) of [pdf] to PNG bytes, constrained to a
  /// [maxSize]px box — used for organizer/convert thumbnails.
  Future<Uint8List> renderPage(File pdf, int index,
      {int maxSize = 240, String? password}) async {
    final doc = await _engine.open(FileSource(pdf), password: password);
    try {
      final page = await doc
          .render(
            pages: PdfPages.single(index),
            size: PdfRenderSize.thumbnail(maxSize),
          )
          .first;
      return page.data;
    } finally {
      await doc.dispose();
    }
  }

  /// Extract all text from [pdf] as plain text.
  Future<String> extractText(File pdf, {String? password}) async {
    final doc = await _engine.open(FileSource(pdf), password: password);
    try {
      return await doc.extract(pages: PdfPages.all());
    } finally {
      await doc.dispose();
    }
  }

  // ------------------------------------------------------------ page ops

  /// Merge [inputs] (in the given order) into one PDF.
  Future<File> merge(List<File> inputs) async {
    final out = await _outFile('merged');
    final sink = await FileSink.create(out);
    try {
      await _engine.merge(
          [for (final f in inputs) FileSource(f)], sink);
    } finally {
      await sink.close();
    }
    return out;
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
    final out = await _outFile('organized');
    final sink = await FileSink.create(out);
    final editor = await _engine.edit(FileSource(pdf), password: password);
    try {
      // selectPages both drops removed pages and applies the new order.
      await editor.selectPages(pages);
      // After selectPages, indices refer to positions in the new order, so map
      // each kept original page to its new position before rotating.
      for (var newPos = 0; newPos < pages.length; newPos++) {
        final degrees = rotations[pages[newPos]] ?? 0;
        if (degrees % 360 != 0) {
          await editor.rotatePage(newPos, degrees: degrees % 360);
        }
      }
      await editor.save(sink);
    } finally {
      await editor.dispose();
      await sink.close();
    }
    return out;
  }

  /// Extract the given [pages] (0-based) into a single new PDF, preserving
  /// their order. Used by "Split by ranges".
  Future<File> extractPages(File pdf, List<int> pages,
      {String? password}) async {
    final out = await _outFile('pages');
    final sink = await FileSink.create(out);
    final editor = await _engine.edit(FileSource(pdf), password: password);
    try {
      await editor.selectPages(pages);
      await editor.save(sink);
    } finally {
      await editor.dispose();
      await sink.close();
    }
    return out;
  }

  /// Split [pdf] into chunks of [every] pages, returning one file per chunk.
  Future<List<File>> splitEvery(File pdf, int every) async {
    await ensureReady();
    final outputs = <File>[];
    final sinks = <_SyncFileSink>[];
    await _engine.split(FileSource(pdf), (index) {
      // sinkFactory is synchronous, so open the file synchronously here.
      final file = File(_outPathSync('part_${index + 1}'));
      final sink = _SyncFileSink(file);
      outputs.add(file);
      sinks.add(sink);
      return sink;
    }, every: every);
    for (final s in sinks) {
      s.close();
    }
    return outputs;
  }

  // ---------------------------------------------------------------- convert

  /// Build a single PDF from [images] (one page per image, order preserved).
  Future<File> imagesToPdf(List<File> images) async {
    final out = await _outFile('images');
    final sink = await FileSink.create(out);
    try {
      await _engine
          .imagesToPdf([for (final f in images) FileSource(f)], sink);
    } finally {
      await sink.close();
    }
    return out;
  }

  /// Render every page of [pdf] to a PNG file, returning the file list.
  Future<List<File>> pdfToImages(File pdf,
      {int maxSize = 1600, String? password}) async {
    final doc = await _engine.open(FileSource(pdf), password: password);
    final files = <File>[];
    try {
      var i = 0;
      await for (final page in doc.render(
        pages: PdfPages.all(),
        size: PdfRenderSize.thumbnail(maxSize),
      )) {
        final f = await _outFile('page_${i + 1}', ext: 'png');
        await f.writeAsBytes(page.data, flush: true);
        files.add(f);
        i++;
      }
    } finally {
      await doc.dispose();
    }
    return files;
  }

  // ------------------------------------------------------------ compress/secure

  /// Recompress images and drop unused objects to shrink [pdf].
  Future<File> compress(File pdf,
      {int imageQuality = 60, String? password}) async {
    // compress() opens its own editor; for encrypted inputs we can't pass a
    // password, so decrypt first if needed is handled by callers.
    final out = await _outFile('compressed');
    final sink = await FileSink.create(out);
    try {
      await _engine.compress(FileSource(pdf), sink,
          imageQuality: imageQuality);
    } finally {
      await sink.close();
    }
    return out;
  }

  /// Password-protect [pdf] with AES-256. [password] becomes both the user and
  /// owner password (user must enter it to open).
  Future<File> encrypt(File pdf, String password) async {
    final out = await _outFile('protected');
    final sink = await FileSink.create(out);
    try {
      await _engine.encrypt(
        FileSource(pdf),
        sink,
        encryption: PdfEncryptionConfig(
          ownerPassword: password,
          userPassword: password,
          algorithm: PdfEncryptionAlgorithm.aes256,
        ),
      );
    } finally {
      await sink.close();
    }
    return out;
  }

  /// Remove password protection from [pdf] given its [password].
  Future<File> decrypt(File pdf, String password) async {
    final out = await _outFile('unlocked');
    final sink = await FileSink.create(out);
    try {
      await _engine.decrypt(FileSource(pdf), sink, password: password);
    } finally {
      await sink.close();
    }
    return out;
  }

  // ---------------------------------------------------------------- text→pdf

  /// Generate a new, plain PDF from [text] (uses the `pdf` package's MultiPage
  /// for reliable pagination). Returns the output file.
  Future<File> textToPdf(String text, {String? title}) async {
    final doc = pw.Document(title: title);
    doc.addPage(
      pw.MultiPage(
        pageFormat: pw_pdf.PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(40),
        build: (context) => [
          if (title != null && title.trim().isNotEmpty) ...[
            pw.Header(level: 0, text: title),
            pw.SizedBox(height: 8),
          ],
          pw.Paragraph(
            text: text.isEmpty ? ' ' : text,
            style: const pw.TextStyle(fontSize: 11, lineSpacing: 2),
          ),
        ],
      ),
    );
    final out = await _outFile('text');
    await out.writeAsBytes(await doc.save(), flush: true);
    return out;
  }

  /// Save [text] to a `.txt` file in the cache dir for sharing.
  Future<File> textToTxt(String text) async {
    final out = await _outFile('text', ext: 'txt');
    await out.writeAsString(text, flush: true);
    return out;
  }

  // ---------------------------------------------------------------- helpers

  static final RegExp _pageRangeToken = RegExp(r'^(\d+)(?:\s*-\s*(\d+))?$');

  /// Parse a human page-range string like `"1-3, 5, 8-10"` into a de-duplicated,
  /// ordered list of 0-based page indices, clamped to `[1, pageCount]`.
  /// Returns an empty list if nothing valid is found.
  static List<int> parsePageRanges(String input, {required int pageCount}) {
    final result = <int>[];
    final seen = <int>{};
    for (final raw in input.split(RegExp(r'[,\s]+'))) {
      final token = raw.trim();
      if (token.isEmpty) continue;
      final m = _pageRangeToken.firstMatch(token);
      if (m == null) continue;
      final a = int.parse(m.group(1)!);
      final b = m.group(2) != null ? int.parse(m.group(2)!) : a;
      final lo = a <= b ? a : b;
      final hi = a <= b ? b : a;
      for (var page = lo; page <= hi; page++) {
        if (page < 1 || page > pageCount) continue;
        final zero = page - 1;
        if (seen.add(zero)) result.add(zero);
      }
    }
    return result;
  }

  Future<Directory> _dir() async {
    final tmp = await getTemporaryDirectory();
    final dir = Directory(p.join(tmp.path, 'pdf_tools'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<File> _outFile(String stem, {String ext = 'pdf'}) async {
    final dir = await _dir();
    final ts = DateTime.now().millisecondsSinceEpoch;
    return File(p.join(dir.path, '${stem}_$ts.$ext'));
  }

  // Synchronous path builder used inside split()'s sync sinkFactory. The dir is
  // created ahead of the split call by the caller via _ensureDir().
  String? _cachedDirPath;
  String _outPathSync(String stem) {
    final ts = DateTime.now().microsecondsSinceEpoch;
    return p.join(_cachedDirPath!, '${stem}_$ts.pdf');
  }

  /// Must be awaited before calling [splitEvery] so the sync sinkFactory has a
  /// directory to write into.
  Future<void> ensureReady() async {
    _cachedDirPath = (await _dir()).path;
  }
}

/// A synchronous, file-backed [DataSink] for [PdfService.splitEvery], whose
/// `sinkFactory` must return a sink without awaiting. Opens the file eagerly
/// (truncating) and streams each chunk straight to disk; the caller [close]s
/// every sink once the split finishes.
class _SyncFileSink implements DataSink {
  _SyncFileSink(File file) : _raf = file.openSync(mode: FileMode.write);
  final RandomAccessFile _raf;
  bool _closed = false;

  @override
  void write(Uint8List chunk) => _raf.writeFromSync(chunk);

  void close() {
    if (_closed) return;
    _closed = true;
    _raf.flushSync();
    _raf.closeSync();
  }
}
