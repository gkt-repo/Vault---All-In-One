import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_manipulator/pdf_manipulator.dart'
    show PdfPageInfo, PdfRect, SearchResult;

import '../pdf_font_registry.dart';
import '../pdf_service.dart';
import '../widgets/pdf_busy.dart';
import '../widgets/pdf_result.dart';

// ---------------------------------------------------------------------------
// Enums & Models
// ---------------------------------------------------------------------------

enum EditorMode { selectText, addText, paintBrush, eyedropper }

enum BrushShape { circle, square, rectangleBox }

class DrawingStroke {
  DrawingStroke({
    required this.points,
    required this.color,
    required this.strokeWidth,
    required this.shape,
    this.zoomScale = 1.0,
    this.rectBox,
  });

  final List<Offset> points;
  final Color color;
  final double strokeWidth;
  final BrushShape shape;
  final double zoomScale;
  Rect? rectBox;
}

class AddedTextElement {
  AddedTextElement({
    required this.id,
    required this.text,
    required this.position,
    required this.fontSize,
    required this.color,
    required this.bgColor,
    required this.fontFamily,
    required this.isBold,
    required this.isItalic,
    this.opacity = 1.0,
    this.alignment = TextAlign.left,
  });

  final String id;
  String text;
  Offset position;
  double fontSize;
  Color color;
  Color bgColor;
  String fontFamily;
  bool isBold;
  bool isItalic;
  double opacity;
  TextAlign alignment;
}

class _ReplacementRecord {
  _ReplacementRecord({required this.originalRun, required this.element});
  final PdfTextRun originalRun;
  final AddedTextElement element;
}

class _EditorSnapshot {
  _EditorSnapshot(
    this.file,
    this.strokes,
    this.texts,
    this.replacements,
    this.pageIndex,
  );
  final File? file;
  final Map<int, List<DrawingStroke>> strokes;
  final Map<int, List<AddedTextElement>> texts;
  final Map<String, _ReplacementRecord> replacements;
  final int pageIndex;
}

DrawingStroke _copyStroke(DrawingStroke s) => DrawingStroke(
  points: List.of(s.points),
  color: s.color,
  strokeWidth: s.strokeWidth,
  shape: s.shape,
  zoomScale: s.zoomScale,
  rectBox: s.rectBox,
);

AddedTextElement _copyText(AddedTextElement e) => AddedTextElement(
  id: e.id,
  text: e.text,
  position: e.position,
  fontSize: e.fontSize,
  color: e.color,
  bgColor: e.bgColor,
  fontFamily: e.fontFamily,
  isBold: e.isBold,
  isItalic: e.isItalic,
  opacity: e.opacity,
  alignment: e.alignment,
);

// ---------------------------------------------------------------------------
// Main Widget
// ---------------------------------------------------------------------------

class TextEditorScreen extends StatefulWidget {
  const TextEditorScreen({super.key});

  @override
  State<TextEditorScreen> createState() => _TextEditorScreenState();
}

class _TextEditorScreenState extends State<TextEditorScreen> {
  File? _file;
  String? _sourceName;
  List<PdfPageInfo>? _pages;
  int _pageIndex = 0;

  // Interactive Zoom Controller & Pointer Tracker
  final TransformationController _transformationController =
      TransformationController();
  final Set<int> _activePointers = {};

  // Caches
  final Map<int, Uint8List> _images = {};
  final Map<int, List<PdfTextRun>> _wordRuns = {};
  final Map<int, List<PdfTextRun>> _lineRuns = {};
  final Set<int> _loading = {};
  final Set<int> _failed = {};

  // Active Editor Settings
  EditorMode _activeMode = EditorMode.selectText;
  bool _lineEditMode = false;
  BrushShape _brushShape = BrushShape.circle;
  double _brushSize = 16.0;
  Color _selectedColor = Colors.white; // Default for erase/paint

  // Typography Settings
  String _selectedFontFamily = PdfFontRegistry.defaultFamily;
  double _selectedFontSize = 18.0;
  bool _selectedIsBold = false;
  bool _selectedIsItalic = false;
  double _selectedOpacity = 1.0;
  Color _textColor = Colors.black;
  Color _textBgColor = Colors.transparent;

  // Currently selected AddedTextElement ID
  String? _selectedTextId;

  // Per-page active drawing strokes & text elements
  final Map<int, List<DrawingStroke>> _pageStrokes = {};
  final Map<int, List<AddedTextElement>> _pageTextElements = {};
  final Map<String, _ReplacementRecord> _replacements = {};

  final List<_EditorSnapshot> _undo = [];
  final List<_EditorSnapshot> _redo = [];

  // Current drawing stroke in progress
  DrawingStroke? _currentStroke;
  Offset? _rectStartPoint;
  Offset? _rectEndPoint;

  bool _isSaving = false;
  bool _openingEditDialog = false;
  int _fileGen = 0;

  bool get _hasAnyPendingEdits =>
      _pageStrokes.values.any((s) => s.isNotEmpty) ||
      _pageTextElements.values.any((t) => t.isNotEmpty);

  // Preset Colors for Palette
  static const List<Color> _presetColors = [
    Colors.white,
    Colors.black,
    Color(0xFFE53935), // Red
    Color(0xFF1E88E5), // Blue
    Color(0xFF43A047), // Green
    Color(0xFFFDD835), // Yellow
    Color(0xFF8E24AA), // Purple
    Color(0xFFFB8C00), // Orange
    Color(0xFF6D4C41), // Brown
  ];

  @override
  void initState() {
    super.initState();
    _transformationController.addListener(_onTransform);
  }

  void _onTransform() {
    if (mounted) setState(() {});
  }

  void _resetGesture() {
    _activePointers.clear();
    _resetCurrentStroke();
  }

  void _resetCurrentStroke() {
    _currentStroke = null;
    _rectStartPoint = null;
    _rectEndPoint = null;
  }

  @override
  void dispose() {
    _transformationController.removeListener(_onTransform);
    _transformationController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Load & Pick
  // ---------------------------------------------------------------------------

  Future<void> _pick() async {
    if (_file != null && (_hasAnyPendingEdits || _replacements.isNotEmpty)) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Discard unsaved edits?'),
          content: const Text(
            'Opening another PDF will discard your current edits unless you export first.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Discard'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    final file = await runPdfTask(
      context,
      PdfService.instance.pickPdf,
      message: 'Selecting PDF…',
    );
    if (file == null || !mounted) return;
    final pages = await runPdfTask(
      context,
      () => PdfService.instance.pageInfos(file),
      message: 'Opening…',
    );
    if (pages == null || pages.isEmpty || !mounted) return;
    setState(() {
      _resetGesture();
      _file = file;
      _fileGen++;
      _sourceName = p.basename(file.path);
      _pages = pages;
      _pageIndex = 0;
      _images.clear();
      _wordRuns.clear();
      _lineRuns.clear();
      _loading.clear();
      _failed.clear();
      _pageStrokes.clear();
      _pageTextElements.clear();
      _replacements.clear();
      _undo.clear();
      _redo.clear();
      _selectedTextId = null;
      _transformationController.value = Matrix4.identity();
    });
    _loadPage(0);
  }

  Future<void> _loadPage(int index) async {
    final file = _file;
    final gen = _fileGen;
    if (file == null || _loading.contains(index)) return;

    final needImage = !_images.containsKey(index);
    final needRuns = !_wordRuns.containsKey(index) || !_lineRuns.containsKey(index);
    if (!needImage && !needRuns) return;

    _loading.add(index);
    try {
      final results = await Future.wait<Object?>([
        if (needImage)
          PdfService.instance.renderPage(file, index, maxSize: 1600)
        else
          Future.value(),
        if (needRuns)
          PdfService.instance
              .detectPageRuns(file, index)
              .catchError(
                (Object _) =>
                    (words: <PdfTextRun>[], lines: <PdfTextRun>[]),
              )
        else
          Future.value(),
      ]);
      if (!mounted || gen != _fileGen) return;
      setState(() {
        if (needImage) {
          _images[index] = results[0] as Uint8List;
          while (_images.length > 8) {
            final oldest = _images.keys.firstWhere(
              (key) => key != _pageIndex && key != index,
              orElse: () => _images.keys.first,
            );
            _images.remove(oldest);
          }
        }
        if (needRuns) {
          final parsed =
              results[1] as ({List<PdfTextRun> words, List<PdfTextRun> lines});
          _wordRuns[index] = parsed.words;
          _lineRuns[index] = parsed.lines;
        }
        _failed.remove(index);
      });
    } catch (_) {
      if (mounted && gen == _fileGen) setState(() => _failed.add(index));
    } finally {
      if (gen == _fileGen) _loading.remove(index);
    }
  }

  // ---------------------------------------------------------------------------
  // Zoom Controls
  // ---------------------------------------------------------------------------

  void _zoomIn() {
    setState(() {
      final matrix = _transformationController.value.clone();
      // ignore: deprecated_member_use
      matrix.scale((5 / matrix.getMaxScaleOnAxis()).clamp(1.0, 1.3));
      _transformationController.value = matrix;
    });
  }

  void _zoomOut() {
    setState(() {
      final matrix = _transformationController.value.clone();
      // ignore: deprecated_member_use
      matrix.scale((1 / matrix.getMaxScaleOnAxis()).clamp(0.77, 1.0));
      _transformationController.value = matrix;
    });
  }

  void _resetZoom() {
    setState(() {
      _transformationController.value = Matrix4.identity();
    });
  }

  // ---------------------------------------------------------------------------
  // Undo & Redo & Clear Controls
  // ---------------------------------------------------------------------------

  _EditorSnapshot _snapshot() => _EditorSnapshot(
    _file,
    {
      for (final e in _pageStrokes.entries)
        e.key: e.value.map(_copyStroke).toList(),
    },
    {
      for (final e in _pageTextElements.entries)
        e.key: e.value.map(_copyText).toList(),
    },
    {
      for (final e in _replacements.entries)
        e.key: _ReplacementRecord(
          originalRun: e.value.originalRun,
          element: _copyText(e.value.element),
        ),
    },
    _pageIndex,
  );

  void _recordEdit() {
    _undo.add(_snapshot());
    if (_undo.length > 40) _undo.removeAt(0);
    _redo.clear();
  }

  void _restore(_EditorSnapshot snapshot) {
    final fileChanged = _file?.path != snapshot.file?.path;
    setState(() {
      _resetGesture();
      _file = snapshot.file;
      _pageIndex = snapshot.pageIndex;
      _transformationController.value = Matrix4.identity();
      _pageStrokes
        ..clear()
        ..addAll({
          for (final e in snapshot.strokes.entries)
            e.key: e.value.map(_copyStroke).toList(),
        });
      _pageTextElements
        ..clear()
        ..addAll({
          for (final e in snapshot.texts.entries)
            e.key: e.value.map(_copyText).toList(),
        });
      _replacements
        ..clear()
        ..addAll({
          for (final e in snapshot.replacements.entries)
            e.key: _ReplacementRecord(
              originalRun: e.value.originalRun,
              element: _copyText(e.value.element),
            ),
        });
      _selectedTextId = null;
      if (fileChanged) {
        _fileGen++;
        _images.clear();
        _wordRuns.clear();
        _lineRuns.clear();
        _loading.clear();
        _failed.clear();
      }
    });
    _loadPage(_pageIndex);
  }

  void _undoLastEdit() {
    if (_isSaving || _undo.isEmpty) return;
    _redo.add(_snapshot());
    _restore(_undo.removeLast());
  }

  void _redoLastEdit() {
    if (_isSaving || _redo.isEmpty) return;
    _undo.add(_snapshot());
    _restore(_redo.removeLast());
  }

  void _clearPageEdits() {
    if ((_pageStrokes[_pageIndex]?.isEmpty ?? true) &&
        (_pageTextElements[_pageIndex]?.isEmpty ?? true)) {
      return;
    }
    _recordEdit();
    setState(() {
      _resetGesture();
      _pageStrokes[_pageIndex]?.clear();
      _pageTextElements[_pageIndex]?.clear();
      _selectedTextId = null;
    });
  }

  // ---------------------------------------------------------------------------
  // Eyedropper & Auto Detection
  // ---------------------------------------------------------------------------

  Future<void> _handleEyedropperTap(Offset localPos, Size containerSize) async {
    final generation = _fileGen;
    final pageIndex = _pageIndex;
    final png = _images[pageIndex];
    if (png == null) return;
    final color = await PdfService.sampleColorAtPoint(
      png,
      localPos,
      containerSize,
    );
    if (!mounted || generation != _fileGen || pageIndex != _pageIndex) return;
    setState(() {
      _selectedColor = color;
      _textColor = color;
    });
    final hex = color
        .toARGB32()
        .toRadixString(16)
        .padLeft(8, '0')
        .substring(2)
        .toUpperCase();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
            ),
            const SizedBox(width: 12),
            Text('Color picked: #$hex'),
          ],
        ),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  String _replacementKey(SearchResult match) =>
      '${match.page}:${match.rect.x}:${match.rect.y}:${match.rect.width}:${match.rect.height}';

  Future<void> _editExistingLine(PdfTextRun run) async {
    if (_isSaving || _openingEditDialog) return;
    _openingEditDialog = true;
    final match = run.match;
    final generation = _fileGen;
    final existing = _replacements[_replacementKey(match)]?.element;
    final png = _images[match.page];
    final info = _pages?[match.page];

    Color? detectedBg;
    Color? detectedFg;
    String? detectedFont;
    double? detectedSize;
    bool? detectedBold;
    bool? detectedItalic;
    try {
      if (existing == null && png != null && info != null) {
        final props = await PdfService.detectFontProperties(
          png,
          match.rect,
          info,
          run: run,
        );
        detectedBg = props.bg;
        detectedFg = props.fg;
        detectedFont = props.fontFamily;
        detectedSize = props.fontSize;
        detectedBold = props.isBold;
        detectedItalic = props.isItalic;
      }
    } finally {
      _openingEditDialog = false;
    }

    if (!mounted ||
        generation != _fileGen ||
        match.page != _pageIndex ||
        _activeMode != EditorMode.selectText) {
      return;
    }
    final detectedNote =
        existing == null && run.fontName.isNotEmpty && detectedFont != null
        ? 'Detected: ${PdfFontRegistry.stripSubsetPrefix(run.fontName)} → $detectedFont'
        : null;
    _showTextEditDialog(
      initialText: existing?.text ?? match.text,
      element: existing,
      initialOpacity: 1.0,
      initialFg: detectedFg,
      initialBg: detectedBg,
      initialFontFamily: detectedFont,
      initialFontSize: detectedSize,
      initialIsBold: detectedBold,
      initialIsItalic: detectedItalic,
      initialAlignment: existing?.alignment ?? TextAlign.left,
      detectedFontNote: detectedNote,
      isReplacement: true,
      title: run.isLine ? 'Edit Line' : 'Edit Text',
      onSave:
          (
            newText,
            font,
            size,
            isBold,
            isItalic,
            opacity,
            fgColor,
            bgColor,
            alignment,
          ) async {
            await _applyTextReplacement(
              run,
              newText,
              fgColor,
              bgColor,
              font: font,
              size: size,
              isBold: isBold,
              isItalic: isItalic,
              opacity: opacity,
              alignment: alignment,
            );
          },
    );
  }

  Future<void> _addNewTextAt(Offset displayPos, Size displaySize) async {
    final info = _pages?[_pageIndex];
    if (info == null) return;

    final fracX = (displayPos.dx / displaySize.width).clamp(0.0, 0.90);
    final fracY = (displayPos.dy / displaySize.height).clamp(0.0, 0.90);

    _showTextEditDialog(
      initialText: '',
      initialOpacity: _selectedOpacity,
      title: 'Add New Text',
      onSave:
          (
            newText,
            font,
            size,
            isBold,
            isItalic,
            opacity,
            fgColor,
            bgColor,
            alignment,
          ) {
            if (newText.trim().isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Enter some text first.')),
              );
              return;
            }
            final newId = DateTime.now().microsecondsSinceEpoch.toString();
            final newElem = AddedTextElement(
              id: newId,
              text: newText,
              position: Offset(fracX, fracY),
              fontSize: size,
              color: fgColor,
              bgColor: bgColor,
              fontFamily: font,
              isBold: isBold,
              isItalic: isItalic,
              opacity: opacity,
              alignment: alignment,
            );
            setState(() {
              _recordEdit();
              _pageTextElements.putIfAbsent(_pageIndex, () => []).add(newElem);
              _selectedTextId = newId;
            });
          },
    );
  }

  // ---------------------------------------------------------------------------
  // Text Edit Dialog (With Fade / Opacity Slider 2% to 100%)
  // ---------------------------------------------------------------------------

  void _showTextEditDialog({
    required String initialText,
    double initialOpacity = 1.0,
    Color? initialFg,
    Color? initialBg,
    String? initialFontFamily,
    double? initialFontSize,
    bool? initialIsBold,
    bool? initialIsItalic,
    TextAlign initialAlignment = TextAlign.left,
    String? detectedFontNote,
    bool isReplacement = false,
    AddedTextElement? element,
    required String title,
    required Function(
      String text,
      String fontFamily,
      double fontSize,
      bool isBold,
      bool isItalic,
      double opacity,
      Color fgColor,
      Color bgColor,
      TextAlign alignment,
    )
    onSave,
  }) {
    String font = PdfFontRegistry.normalizeFamily(
      element?.fontFamily ?? initialFontFamily ?? _selectedFontFamily,
    );
    double size = element?.fontSize ?? initialFontSize ?? _selectedFontSize;
    bool bold = element?.isBold ?? initialIsBold ?? _selectedIsBold;
    bool italic = element?.isItalic ?? initialIsItalic ?? _selectedIsItalic;
    double opacity = element?.opacity ?? initialOpacity;
    Color fg = element?.color ?? initialFg ?? _textColor;
    Color bg = element?.bgColor ?? initialBg ?? _textBgColor;
    TextAlign alignment = element?.alignment ?? initialAlignment;
    String? sizeError;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _TextEditSheet(
        initialText: initialText,
        initialSize: PdfFontRegistry.formatSize(size),
        builder: (ctx, controller, sizeController) => StatefulBuilder(
          builder: (context, setModalState) => Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(title, style: Theme.of(ctx).textTheme.titleMedium),
                  if (detectedFontNote != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        detectedFontNote,
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    maxLines: 3,
                    minLines: 1,
                    textAlign: alignment,
                    style: TextStyle(
                      fontFamily: font,
                      fontFamilyFallback: const [
                        'Carlito',
                        'LiberationSans',
                        'sans-serif',
                      ],
                      fontSize: size.clamp(4.0, 36.0),
                      fontWeight: bold ? FontWeight.bold : FontWeight.normal,
                      fontStyle: italic ? FontStyle.italic : FontStyle.normal,
                      color: fg.withValues(alpha: fg.a * opacity),
                    ),
                    decoration: InputDecoration(
                      border: const OutlineInputBorder(),
                      filled: true,
                      // Replacement patches keep background opaque so old glyphs
                      // never bleed through. When bg is transparent, show a
                      // subtle contrasting backdrop inside the editor field so
                      // black text in Dark Mode / white text in Light Mode
                      // stays readable without altering the saved bgColor.
                      fillColor: bg == Colors.transparent
                          ? (fg.computeLuminance() > 0.55
                                ? const Color(0xFF2B2B2B)
                                : const Color(0xFFF5F5F5))
                          : (isReplacement
                                ? bg
                                : bg.withValues(alpha: bg.a * opacity)),
                    ),
                  ),
                  if (isReplacement && (opacity < 1 || bg == Colors.transparent))
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Background stays opaque to cover the original text.',
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: font,
                          decoration: const InputDecoration(
                            labelText: 'Font',
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                          ),
                          items: [
                            for (final choice in PdfFontRegistry.choices)
                              DropdownMenuItem(
                                value: choice.family,
                                child: Text(
                                  choice.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              setModalState(() => font = val);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 110,
                        child: TextField(
                          controller: sizeController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Size',
                            isDense: true,
                            errorText: sizeError,
                          ),
                          onChanged: (val) {
                            final parsed = double.tryParse(val.trim());
                            if (parsed != null &&
                                parsed.isFinite &&
                                parsed >= 2 &&
                                parsed <= 120) {
                              setModalState(() {
                                size = parsed;
                                sizeError = null;
                              });
                            } else {
                              setModalState(() => sizeError = '2–120');
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  if (isReplacement) ...[
                    const SizedBox(height: 8),
                    SegmentedButton<TextAlign>(
                      segments: const [
                        ButtonSegment(
                          value: TextAlign.left,
                          icon: Icon(Icons.format_align_left, size: 16),
                          label: Text('Left'),
                        ),
                        ButtonSegment(
                          value: TextAlign.center,
                          icon: Icon(Icons.format_align_center, size: 16),
                          label: Text('Center'),
                        ),
                        ButtonSegment(
                          value: TextAlign.right,
                          icon: Icon(Icons.format_align_right, size: 16),
                          label: Text('Right'),
                        ),
                      ],
                      selected: {alignment},
                      onSelectionChanged: (val) =>
                          setModalState(() => alignment = val.first),
                    ),
                  ],
                  const SizedBox(height: 8),

                  // Fade / Opacity Slider (2% to 100%)
                  Row(
                    children: [
                      const Icon(Icons.opacity, size: 18),
                      const SizedBox(width: 6),
                      Text(
                        'Fade: ${(opacity * 100).round()}%',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Expanded(
                        child: Slider(
                          value: opacity.clamp(0.02, 1.0),
                          min: 0.02,
                          max: 1.0,
                          divisions: 49,
                          label: '${(opacity * 100).round()}%',
                          onChanged: (val) {
                            setModalState(() => opacity = val);
                          },
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 4),
                  Row(
                    children: [
                      FilterChip(
                        label: const Text('Bold'),
                        selected: bold,
                        onSelected: (val) => setModalState(() => bold = val),
                      ),
                      const SizedBox(width: 8),
                      FilterChip(
                        label: const Text('Italic'),
                        selected: italic,
                        onSelected: (val) => setModalState(() => italic = val),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: _ColorSwatchIcon(color: fg, label: 'A'),
                        tooltip: 'Text Color',
                        onPressed: () => _pickColorDialog(
                          current: fg,
                          onSelected: (c) => setModalState(() => fg = c),
                        ),
                      ),
                      IconButton(
                        icon: _ColorSwatchIcon(
                          color: bg,
                          isFill: true,
                        ),
                        tooltip: 'Background Fill',
                        onPressed: () => _pickColorDialog(
                          current: bg,
                          onSelected: (c) => setModalState(() => bg = c),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () {
                      final text = controller.text;
                      final parsedSize = double.tryParse(
                        sizeController.text.trim(),
                      );
                      final finalSize =
                          (parsedSize != null && parsedSize.isFinite
                                  ? parsedSize
                                  : size)
                              .clamp(2.0, 120.0);
                      // Only persist style changes into global Add Text defaults
                      // when editing/adding free text — never pollute Add Text
                      // with auto-sampled PDF table colors or tiny sizes.
                      if (!isReplacement) {
                        setState(() {
                          _selectedFontFamily = font;
                          _selectedFontSize = finalSize;
                          _selectedIsBold = bold;
                          _selectedIsItalic = italic;
                          _selectedOpacity = opacity;
                          _textColor = fg;
                          _textBgColor = bg;
                        });
                      }
                      Navigator.pop(ctx);
                      onSave(
                        text,
                        font,
                        finalSize,
                        bold,
                        italic,
                        opacity,
                        fg,
                        bg,
                        alignment,
                      );
                    },
                    child: const Text('Apply Text'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _pickColorDialog({
    Color? current,
    required ValueChanged<Color> onSelected,
  }) {
    final extras = <Color>[
      if (current != null &&
          current != Colors.transparent &&
          !_presetColors.contains(current))
        current,
      if (_selectedColor != Colors.transparent &&
          _selectedColor != current &&
          !_presetColors.contains(_selectedColor))
        _selectedColor,
    ];
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Select Color'),
        content: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            GestureDetector(
              onTap: () {
                onSelected(Colors.transparent);
                Navigator.pop(ctx);
              },
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: current == Colors.transparent
                        ? Theme.of(ctx).colorScheme.primary
                        : Colors.grey,
                    width: current == Colors.transparent ? 2.5 : 1,
                  ),
                ),
                child: const Icon(Icons.clear, size: 20),
              ),
            ),
            for (final c in [..._presetColors, ...extras])
              GestureDetector(
                onTap: () {
                  onSelected(c);
                  Navigator.pop(ctx);
                },
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: current == c
                          ? Theme.of(ctx).colorScheme.primary
                          : Colors.grey,
                      width: current == c ? 2.5 : 1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Save & Apply
  // ---------------------------------------------------------------------------

  Future<void> _applyTextReplacement(
    PdfTextRun run,
    String newText,
    Color fg,
    Color bg, {
    required String font,
    required double size,
    required bool isBold,
    required bool isItalic,
    required double opacity,
    required TextAlign alignment,
  }) async {
    final match = run.match;
    final file = _file;
    if (file == null || _isSaving) return;
    setState(() => _isSaving = true);
    try {
      final out = await PdfService.instance.replaceTextMatches(
        file,
        [match],
        newText,
        fontFamily: font,
        fontSize: size,
        isBold: isBold,
        isItalic: isItalic,
        opacity: opacity,
        foreground: fg,
        background: bg,
        alignment: alignment,
      );
      if (!mounted) return;
      setState(() {
        _recordEdit();
        _file = out;
        final key = _replacementKey(match);
        _replacements[key] = _ReplacementRecord(
          originalRun: run,
          element: AddedTextElement(
            id: key,
            text: newText,
            position: Offset.zero,
            fontSize: size,
            color: fg,
            bgColor: bg,
            fontFamily: font,
            isBold: isBold,
            isItalic: isItalic,
            opacity: opacity,
            alignment: alignment,
          ),
        );
        _fileGen++;
        _loading.clear();
        _images.remove(match.page);
        _wordRuns.remove(match.page);
        _lineRuns.remove(match.page);
      });
      await _loadPage(match.page);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to save text: $e')));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<File> _burnPageEdits(File inputPdf, int pageIdx) async {
    final info = _pages?[pageIdx];
    if (info == null) return inputPdf;

    final strokes = _pageStrokes[pageIdx] ?? [];
    final textElems = _pageTextElements[pageIdx] ?? [];
    if (strokes.isEmpty && textElems.isEmpty) return inputPdf;

    var workingPdf = inputPdf;
    var fallbackTexts = const <PdfVectorTextStamp>[];

    // Stamp added text elements as crisp vector PDF text whenever covered by
    // the bundled fonts; only unsupported scripts fall back to rasterization.
    if (textElems.isNotEmpty) {
      final stamps = [
        for (final elem in textElems)
          PdfVectorTextStamp(
            text: elem.text,
            xFrac: elem.position.dx,
            yFrac: elem.position.dy,
            fontSize: elem.fontSize,
            color: elem.color,
            bgColor: elem.bgColor,
            fontFamily: elem.fontFamily,
            isBold: elem.isBold,
            isItalic: elem.isItalic,
            opacity: elem.opacity,
          ),
      ];
      final vectorRes = await PdfService.instance.stampVectorTextElements(
        workingPdf,
        pageIdx,
        info,
        stamps,
      );
      workingPdf = vectorRes.file;
      fallbackTexts = vectorRes.fallbackElements;
    }

    if (strokes.isEmpty && fallbackTexts.isEmpty) return workingPdf;

    final rawW = info.width;
    final rawH = info.height;
    const scale = 3.0; // 216 DPI for strokes and any non-Latin fallback text

    final canvasW = (rawW * scale).ceil();
    final canvasH = (rawH * scale).ceil();

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, canvasW.toDouble(), canvasH.toDouble()),
    );

    final ew = info.effectiveWidth;
    final eh = info.effectiveHeight;

    canvas.save();
    canvas.scale(scale);
    PdfService.transformUprightToRaw(canvas, rawW, rawH, info.rotation);

    // Draw strokes in upright coordinate space
    for (final stroke in strokes) {
      if (stroke.shape == BrushShape.rectangleBox && stroke.rectBox != null) {
        final r = stroke.rectBox!;
        canvas.drawRect(
          Rect.fromLTRB(r.left * ew, r.top * eh, r.right * ew, r.bottom * eh),
          Paint()..color = stroke.color,
        );
      } else {
        final effectiveWidth = stroke.strokeWidth / stroke.zoomScale;
        final paint = Paint()
          ..color = stroke.color
          ..strokeWidth = effectiveWidth
          ..strokeCap = stroke.shape == BrushShape.circle
              ? StrokeCap.round
              : StrokeCap.square
          ..strokeJoin = stroke.shape == BrushShape.circle
              ? StrokeJoin.round
              : StrokeJoin.miter
          ..style = PaintingStyle.stroke;

        if (stroke.points.length == 1) {
          final p = stroke.points.first;
          final center = Offset(p.dx * ew, p.dy * eh);
          if (stroke.shape == BrushShape.square) {
            canvas.drawRect(
              Rect.fromCenter(
                center: center,
                width: effectiveWidth,
                height: effectiveWidth,
              ),
              Paint()..color = stroke.color,
            );
          } else {
            canvas.drawCircle(
              center,
              effectiveWidth / 2,
              Paint()..color = stroke.color,
            );
          }
        } else {
          for (var i = 0; i < stroke.points.length - 1; i++) {
            canvas.drawLine(
              Offset(stroke.points[i].dx * ew, stroke.points[i].dy * eh),
              Offset(
                stroke.points[i + 1].dx * ew,
                stroke.points[i + 1].dy * eh,
              ),
              paint,
            );
          }
        }
      }
    }

    // Draw only text elements that fell outside bundled font glyph coverage.
    for (final elem in fallbackTexts) {
      final startX = elem.xFrac * ew;
      final startY = elem.yFrac * eh;
      final maxTextWidth = (ew - startX).clamp(1.0, ew);

      final tp = TextPainter(
        text: TextSpan(
          text: elem.text,
          style: TextStyle(
            inherit: false,
            color: elem.color,
            fontSize: elem.fontSize,
            fontFamily: elem.fontFamily,
            fontFamilyFallback: const ['Carlito', 'LiberationSans', 'sans-serif'],
            fontWeight: elem.isBold ? FontWeight.bold : FontWeight.normal,
            fontStyle: elem.isItalic ? FontStyle.italic : FontStyle.normal,
            backgroundColor: elem.bgColor,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: maxTextWidth);

      final pad = elem.fontSize * 0.4;
      canvas.saveLayer(
        Rect.fromLTWH(
          startX - pad,
          startY - pad,
          maxTextWidth + pad * 2,
          tp.height + pad * 2,
        ),
        Paint()..color = Colors.white.withValues(alpha: elem.opacity),
      );
      tp.paint(canvas, Offset(startX, startY));
      canvas.restore();
      tp.dispose();
    }

    canvas.restore();

    final picture = recorder.endRecording();
    final img = await picture.toImage(canvasW, canvasH);
    picture.dispose();
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    final pngBytes = byteData!.buffer.asUint8List();

    final fullRawRect = PdfRect(x: 0, y: 0, width: rawW, height: rawH);

    return await PdfService.instance.stampImagePatch(
      workingPdf,
      pageIdx,
      pngBytes,
      fullRawRect,
    );
  }

  Future<void> _burnAllCanvasEdits() async {
    final file = _file;
    if (file == null || _isSaving) return;
    final pageIndex = _pageIndex;

    final strokes = _pageStrokes[_pageIndex] ?? [];
    final textElems = _pageTextElements[_pageIndex] ?? [];
    if (strokes.isEmpty && textElems.isEmpty) {
      final otherPagesHaveEdits =
          _pageStrokes.entries.any(
            (e) => e.key != pageIndex && e.value.isNotEmpty,
          ) ||
          _pageTextElements.entries.any(
            (e) => e.key != pageIndex && e.value.isNotEmpty,
          );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            otherPagesHaveEdits
                ? 'No new edits on this page (other pages have pending edits; tap Export to save all).'
                : 'No new edits on this page to save.',
          ),
        ),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final out = await _burnPageEdits(file, pageIndex);
      if (!mounted) return;
      setState(() {
        _recordEdit();
        _file = out;
        _fileGen++;
        _loading.clear();
        _pageStrokes[pageIndex]?.clear();
        _pageTextElements[_pageIndex]?.clear();

        _selectedTextId = null;
        _images.remove(_pageIndex);
        _wordRuns.remove(_pageIndex);
        _lineRuns.remove(_pageIndex);
      });

      await _loadPage(_pageIndex);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Edits applied & saved to PDF!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to apply edits: $e')));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _export() async {
    var file = _file;
    if (file == null || _isSaving) return;

    // Auto-burn all pending edits across all pages before exporting/saving
    final pagesToBurn = <int>{};
    _pageStrokes.forEach((page, strokes) {
      if (strokes.isNotEmpty) pagesToBurn.add(page);
    });
    _pageTextElements.forEach((page, textElems) {
      if (textElems.isNotEmpty) pagesToBurn.add(page);
    });

    if (pagesToBurn.isNotEmpty) {
      setState(() => _isSaving = true);
      try {
        for (final pIndex in pagesToBurn) {
          file = await _burnPageEdits(file!, pIndex);
        }
        if (!mounted) return;
        setState(() {
          _recordEdit();
          _file = file;
          _fileGen++;
          _loading.clear();
          _pageStrokes.clear();
          _pageTextElements.clear();

          _selectedTextId = null;
          _images.clear();
          _wordRuns.clear();
          _lineRuns.clear();
        });
        await _loadPage(_pageIndex);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to save edits before export: $e')),
          );
        }
        return;
      } finally {
        if (mounted) setState(() => _isSaving = false);
      }
    }

    if (!mounted || _file == null) return;
    await showPdfResult(context, files: [_file!], title: 'PDF ready');
  }

  // ---------------------------------------------------------------------------
  // Build UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pages = _pages;
    final hasPendingEdits =
        (_pageStrokes[_pageIndex]?.isNotEmpty ?? false) ||
        (_pageTextElements[_pageIndex]?.isNotEmpty ?? false);
    final hasRedoEdits = _redo.isNotEmpty;

    return PopScope(
      canPop: !_isSaving,
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('PDF Editor'),
              if (_sourceName != null)
                Text(
                  _sourceName!,
                  style: Theme.of(context).textTheme.bodySmall,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
          actions: [
            IconButton(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              icon: const Icon(Icons.undo),
              tooltip: 'Undo last edit',
              onPressed: !_isSaving && _undo.isNotEmpty ? _undoLastEdit : null,
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              icon: const Icon(Icons.redo),
              tooltip: 'Redo edit',
              onPressed: !_isSaving && hasRedoEdits ? _redoLastEdit : null,
            ),
            if (_file != null)
              IconButton(
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                icon: Icon(
                  Icons.check_circle,
                  color: hasPendingEdits ? scheme.primary : null,
                ),
                tooltip: 'Apply & Save Page Edits',
                onPressed: _isSaving ? null : _burnAllCanvasEdits,
              ),
            if (_file != null)
              IconButton(
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                icon: const Icon(Icons.ios_share),
                tooltip: 'Export PDF',
                onPressed: _isSaving ? null : _export,
              ),
            if (_file != null)
              PopupMenuButton<String>(
                enabled: !_isSaving,
                tooltip: 'More options',
                onSelected: (value) {
                  if (value == 'clear') _clearPageEdits();
                  if (value == 'open') _pick();
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'clear',
                    enabled: hasPendingEdits,
                    child: const ListTile(
                      leading: Icon(Icons.clear_all),
                      title: Text('Clear page edits'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'open',
                    child: ListTile(
                      leading: Icon(Icons.folder_open),
                      title: Text('Open another PDF'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ],
              ),
          ],
        ),
        body: pages == null
            ? _buildEmptyState(scheme)
            : AbsorbPointer(
                absorbing: _isSaving,
                child: Column(
                  children: [
                    if (_isSaving) const LinearProgressIndicator(minHeight: 3),
                    _buildModeSelectorBar(scheme),
                    Expanded(child: _buildPageCanvas()),
                    _buildBottomToolControls(scheme),
                    if (pages.length > 1) _buildPageNav(pages.length),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildEmptyState(ColorScheme scheme) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.edit_note_rounded,
          size: 64,
          color: scheme.primary.withValues(alpha: 0.6),
        ),
        const SizedBox(height: 16),
        Text(
          'Pick a PDF to edit, paint, or add text',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _isSaving ? null : _pick,
          icon: const Icon(Icons.upload_file),
          label: const Text('Pick PDF'),
        ),
      ],
    ),
  );

  Widget _buildModeSelectorBar(ColorScheme scheme) => Container(
    color: scheme.surfaceContainerHighest,
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: [
        _buildModeTab(
          mode: EditorMode.selectText,
          icon: Icons.touch_app,
          label: 'Edit Text',
        ),
        _buildModeTab(
          mode: EditorMode.paintBrush,
          icon: Icons.brush,
          label: 'Paint / Erase',
        ),
        _buildModeTab(
          mode: EditorMode.addText,
          icon: Icons.text_fields,
          label: 'Add Text',
        ),
        _buildModeTab(
          mode: EditorMode.eyedropper,
          icon: Icons.colorize,
          label: 'Color Picker',
        ),
      ],
    ),
  );

  Widget _buildModeTab({
    required EditorMode mode,
    required IconData icon,
    required String label,
  }) {
    final selected = _activeMode == mode;
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() {
          _resetGesture();
          _activeMode = mode;
          if (mode != EditorMode.addText) _selectedTextId = null;
        }),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? scheme.primaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 20,
                color: selected
                    ? scheme.onPrimaryContainer
                    : scheme.onSurfaceVariant,
              ),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  color: selected
                      ? scheme.onPrimaryContainer
                      : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomToolControls(ColorScheme scheme) {
    final currentTextElements = _pageTextElements[_pageIndex] ?? [];
    AddedTextElement? selectedElem;
    if (_selectedTextId != null && _activeMode == EditorMode.addText) {
      try {
        selectedElem = currentTextElements.firstWhere(
          (e) => e.id == _selectedTextId,
        );
      } catch (_) {}
    }

    if (selectedElem != null) {
      final elem = selectedElem;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        color: scheme.surfaceContainerHighest,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(Icons.text_fields, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Text: "${elem.text}"',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.edit_note, color: Colors.blue),
                  tooltip: 'Edit Text Content & Styles',
                  onPressed: () {
                    _showTextEditDialog(
                      initialText: elem.text,
                      element: elem,
                      initialOpacity: elem.opacity,
                      title: 'Edit Added Text',
                      onSave:
                          (
                            newText,
                            font,
                            size,
                            isBold,
                            isItalic,
                            opacity,
                            fg,
                            bg,
                            alignment,
                          ) {
                            setState(() {
                              _recordEdit();
                              if (newText.trim().isEmpty) {
                                currentTextElements.remove(elem);
                                _selectedTextId = null;
                                return;
                              }
                              elem.text = newText;
                              elem.fontFamily = font;
                              elem.fontSize = size;
                              elem.isBold = isBold;
                              elem.isItalic = isItalic;
                              elem.opacity = opacity;
                              elem.color = fg;
                              elem.bgColor = bg;
                              elem.alignment = alignment;
                            });
                          },
                    );
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  tooltip: 'Delete Text',
                  onPressed: () {
                    setState(() {
                      _recordEdit();
                      currentTextElements.remove(elem);
                      _selectedTextId = null;
                    });
                  },
                ),
              ],
            ),
            Row(
              children: [
                const Text('Size: '),
                IconButton(
                  icon: const Icon(Icons.remove_circle_outline, size: 20),
                  onPressed: () {
                    setState(() {
                      _recordEdit();
                      elem.fontSize = (elem.fontSize - 1).clamp(2.0, 120.0);
                    });
                  },
                ),
                Expanded(
                  child: Slider(
                    value: elem.fontSize.clamp(2.0, 120.0),
                    min: 2,
                    max: 120,
                    onChangeStart: (_) => _recordEdit(),
                    onChanged: (val) {
                      setState(() => elem.fontSize = val);
                    },
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.add_circle_outline, size: 20),
                  onPressed: () {
                    setState(() {
                      _recordEdit();
                      elem.fontSize = (elem.fontSize + 1).clamp(2.0, 120.0);
                    });
                  },
                ),
                Text('${elem.fontSize.round()}pt'),
              ],
            ),
            Row(
              children: [
                const Icon(Icons.opacity, size: 16),
                const SizedBox(width: 4),
                const Text('Fade: '),
                Expanded(
                  child: Slider(
                    value: elem.opacity.clamp(0.02, 1.0),
                    min: 0.02,
                    max: 1.0,
                    divisions: 49,
                    onChangeStart: (_) => _recordEdit(),
                    onChanged: (val) {
                      setState(() => elem.opacity = val);
                    },
                  ),
                ),
                Text('${(elem.opacity * 100).round()}%'),
              ],
            ),
          ],
        ),
      );
    }

    if (_activeMode == EditorMode.paintBrush) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        color: scheme.surface,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: SegmentedButton<BrushShape>(
                    segments: const [
                      ButtonSegment(
                        value: BrushShape.circle,
                        icon: Icon(Icons.circle, size: 16),
                        label: Text('Circle'),
                      ),
                      ButtonSegment(
                        value: BrushShape.square,
                        icon: Icon(Icons.square, size: 16),
                        label: Text('Square'),
                      ),
                      ButtonSegment(
                        value: BrushShape.rectangleBox,
                        icon: Icon(Icons.crop_landscape, size: 16),
                        label: Text('Box Fill'),
                      ),
                    ],
                    selected: {_brushShape},
                    onSelectionChanged: (val) {
                      setState(() => _brushShape = val.first);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('Size: '),
                Expanded(
                  child: Slider(
                    value: _brushSize,
                    min: 4,
                    max: 60,
                    onChanged: (val) => setState(() => _brushSize = val),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final c in [
                          ..._presetColors,
                          if (!_presetColors.contains(_selectedColor))
                            _selectedColor,
                        ])
                          GestureDetector(
                            onTap: () => setState(() => _selectedColor = c),
                            child: Container(
                              margin: const EdgeInsets.only(left: 4),
                              width: 26,
                              height: 26,
                              decoration: BoxDecoration(
                                color: c,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _selectedColor == c
                                      ? scheme.primary
                                      : Colors.grey,
                                  width: _selectedColor == c ? 3.0 : 1.0,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (_activeMode == EditorMode.eyedropper) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        color: scheme.surfaceContainerHighest,
        child: Row(
          children: [
            const Icon(Icons.info_outline, size: 16),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Tap anywhere on the PDF page to pick color for paint or text.',
                style: TextStyle(fontSize: 12),
              ),
            ),
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: _selectedColor,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
            ),
          ],
        ),
      );
    }

    if (_activeMode == EditorMode.selectText) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        color: scheme.surfaceContainerHighest,
        child: Row(
          children: [
            const Icon(Icons.tune, size: 16),
            const SizedBox(width: 8),
            const Text('Select:', style: TextStyle(fontSize: 12)),
            const SizedBox(width: 8),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                textStyle: const TextStyle(fontSize: 12),
              ),
              segments: const [
                ButtonSegment(value: false, label: Text('Word')),
                ButtonSegment(value: true, label: Text('Line')),
              ],
              selected: {_lineEditMode},
              onSelectionChanged: (val) =>
                  setState(() => _lineEditMode = val.first),
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Use Line to reflow spaces when shortening text.',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11),
              ),
            ),
          ],
        ),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildPageCanvas() {
    final pages = _pages;
    if (pages == null) return const SizedBox.shrink();

    final info = pages[_pageIndex];
    final image = _images[_pageIndex];
    final runs = _lineEditMode ? _lineRuns[_pageIndex] : _wordRuns[_pageIndex];

    if (image == null || runs == null) {
      if (_failed.contains(_pageIndex)) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text("Couldn't load page."),
              ElevatedButton(
                onPressed: () {
                  setState(() => _failed.remove(_pageIndex));
                  _loadPage(_pageIndex);
                },
                child: const Text('Retry'),
              ),
            ],
          ),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }

    final strokes = _pageStrokes[_pageIndex] ?? [];
    final textElems = _pageTextElements[_pageIndex] ?? [];
    final currentZoom = _transformationController.value
        .getMaxScaleOnAxis()
        .clamp(1.0, 10.0);
    final isAddTextMode = _activeMode == EditorMode.addText;

    return LayoutBuilder(
      builder: (context, constraints) {
        return Stack(
          fit: StackFit.expand,
          children: [
            InteractiveViewer(
              transformationController: _transformationController,
              minScale: 1.0,
              maxScale: 5.0,
              scaleEnabled: true,
              panEnabled: _activeMode != EditorMode.paintBrush,
              child: Center(
                child: AspectRatio(
                  aspectRatio: info.effectiveWidth / info.effectiveHeight,
                  child: LayoutBuilder(
                    builder: (context, boxConstraints) {
                      final w = boxConstraints.maxWidth;
                      final h = boxConstraints.maxHeight;
                      final containerSize = Size(w, h);

                      return Listener(
                        onPointerDown: (event) {
                          setState(() => _activePointers.add(event.pointer));
                          if (_activePointers.length > 1) {
                            setState(_resetCurrentStroke);
                          }
                          if (_activePointers.length == 1 &&
                              _activeMode == EditorMode.paintBrush) {
                            final fracPos = Offset(
                              (event.localPosition.dx / w).clamp(0.0, 1.0),
                              (event.localPosition.dy / h).clamp(0.0, 1.0),
                            );
                            if (_brushShape == BrushShape.rectangleBox) {
                              _rectStartPoint = fracPos;
                              _rectEndPoint = fracPos;
                            } else {
                              _currentStroke = DrawingStroke(
                                points: [fracPos],
                                color: _selectedColor,
                                strokeWidth:
                                    _brushSize *
                                    info.effectiveWidth /
                                    w /
                                    _transformationController.value
                                        .getMaxScaleOnAxis(),
                                shape: _brushShape,
                              );
                            }
                            setState(() {});
                          }
                        },
                        onPointerMove: (event) {
                          if (_activePointers.length == 1 &&
                              _activeMode == EditorMode.paintBrush) {
                            final fracPos = Offset(
                              (event.localPosition.dx / w).clamp(0.0, 1.0),
                              (event.localPosition.dy / h).clamp(0.0, 1.0),
                            );
                            if (_brushShape == BrushShape.rectangleBox) {
                              setState(() => _rectEndPoint = fracPos);
                            } else if (_currentStroke != null) {
                              setState(
                                () => _currentStroke!.points.add(fracPos),
                              );
                            }
                          }
                        },
                        onPointerUp: (event) {
                          _activePointers.remove(event.pointer);
                          if (_activePointers.isEmpty &&
                              _activeMode == EditorMode.paintBrush) {
                            if (_brushShape == BrushShape.rectangleBox &&
                                _rectStartPoint != null &&
                                _rectEndPoint != null) {
                              final rect = Rect.fromPoints(
                                _rectStartPoint!,
                                _rectEndPoint!,
                              );
                              if (rect.width >= 0.002 || rect.height >= 0.002) {
                                _recordEdit();
                                _pageStrokes
                                    .putIfAbsent(_pageIndex, () => [])
                                    .add(
                                      DrawingStroke(
                                        points: [],
                                        color: _selectedColor,
                                        strokeWidth: 0,
                                        shape: BrushShape.rectangleBox,
                                        rectBox: rect,
                                      ),
                                    );
                              }
                              _rectStartPoint = null;
                              _rectEndPoint = null;
                            }
                            if (_currentStroke != null) {
                              _recordEdit();
                              _pageStrokes
                                  .putIfAbsent(_pageIndex, () => [])
                                  .add(_currentStroke!);
                            }
                            _currentStroke = null;
                            setState(() {});
                          }
                        },
                        onPointerCancel: (event) {
                          _activePointers.remove(event.pointer);
                          if (_activePointers.isEmpty) {
                            _currentStroke = null;
                            _rectStartPoint = null;
                            _rectEndPoint = null;
                            setState(() {});
                          }
                        },
                        child: GestureDetector(
                          onTapUp: (details) {
                            if (_activeMode == EditorMode.eyedropper) {
                              _handleEyedropperTap(
                                details.localPosition,
                                containerSize,
                              );
                            } else if (_activeMode == EditorMode.addText) {
                              final fracX = details.localPosition.dx / w;
                              final fracY = details.localPosition.dy / h;
                              final pageScale = w / info.effectiveWidth;

                              AddedTextElement? tappedElem;
                              for (final elem in textElems.reversed) {
                                final scaledFont = elem.fontSize * pageScale;
                                final textLines = elem.text.split('\n');
                                final maxLineLen = textLines.fold<int>(
                                  0,
                                  (m, l) => l.length > m ? l.length : m,
                                );
                                final boxW =
                                    ((maxLineLen * scaledFont * 0.6) / w).clamp(
                                      0.0,
                                      1.0 - elem.position.dx,
                                    );
                                final boxH =
                                    (textLines.length * scaledFont * 1.35) / h;
                                if (fracX >= elem.position.dx - 0.03 &&
                                    fracX <= elem.position.dx + boxW + 0.03 &&
                                    fracY >= elem.position.dy - 0.03 &&
                                    fracY <= elem.position.dy + boxH + 0.03) {
                                  tappedElem = elem;
                                  break;
                                }
                              }

                              if (tappedElem != null) {
                                setState(
                                  () => _selectedTextId = tappedElem!.id,
                                );
                              } else {
                                _addNewTextAt(
                                  details.localPosition,
                                  containerSize,
                                );
                              }
                            } else {
                              setState(() => _selectedTextId = null);
                            }
                          },
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              const ColoredBox(color: Colors.white),
                              Image.memory(image, fit: BoxFit.fill),

                              if (_activeMode == EditorMode.selectText)
                                ..._buildSelectTapTargets(runs, info, w, h),

                              IgnorePointer(
                                child: CustomPaint(
                                  size: Size(w, h),
                                  painter: _CanvasEditsPainter(
                                    strokes: strokes,
                                    pageWidth: info.effectiveWidth,
                                    currentStroke: _currentStroke,
                                    previewRect:
                                        _rectStartPoint != null &&
                                            _rectEndPoint != null
                                        ? Rect.fromPoints(
                                            _rectStartPoint!,
                                            _rectEndPoint!,
                                          )
                                        : null,
                                    previewColor: _selectedColor,
                                  ),
                                ),
                              ),

                              // Added Text Overlays (With Opacity Support 2% to 100%)
                              for (final elem in textElems)
                                _InteractiveTextOverlay(
                                  key: ValueKey(elem.id),
                                  element: elem,
                                  canvasWidth: w,
                                  canvasHeight: h,
                                  zoomScale: currentZoom,
                                  isSelected:
                                      isAddTextMode &&
                                      _selectedTextId == elem.id,
                                  isMoveEnabled: isAddTextMode,
                                  onSelect: () {
                                    if (isAddTextMode) {
                                      setState(() => _selectedTextId = elem.id);
                                    }
                                  },
                                  onEditStart: _recordEdit,
                                  pageScale: w / info.effectiveWidth,
                                  onUpdate: () => setState(() {}),
                                  onDelete: () {
                                    setState(() {
                                      _recordEdit();
                                      textElems.remove(elem);
                                      _selectedTextId = null;
                                    });
                                  },
                                  onOpenEditDialog: () {
                                    _showTextEditDialog(
                                      initialText: elem.text,
                                      element: elem,
                                      initialOpacity: elem.opacity,
                                      title: 'Edit Added Text',
                                      onSave:
                                          (
                                            newText,
                                            font,
                                            size,
                                            isBold,
                                            isItalic,
                                            opacity,
                                            fg,
                                            bg,
                                            alignment,
                                          ) {
                                            setState(() {
                                              _recordEdit();
                                              if (newText.trim().isEmpty) {
                                                textElems.remove(elem);
                                                _selectedTextId = null;
                                                return;
                                              }
                                              elem.text = newText;
                                              elem.fontFamily = font;
                                              elem.fontSize = size;
                                              elem.isBold = isBold;
                                              elem.isItalic = isItalic;
                                              elem.opacity = opacity;
                                              elem.color = fg;
                                              elem.bgColor = bg;
                                              elem.alignment = alignment;
                                            });
                                          },
                                    );
                                  },
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),

            // Floating Zoom Control Buttons
            Positioned(
              right: 12,
              bottom: 12,
              child: Card(
                elevation: 4,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.add),
                      tooltip: 'Zoom In',
                      onPressed: _zoomIn,
                    ),
                    IconButton(
                      icon: const Icon(Icons.refresh),
                      tooltip: 'Reset Zoom (100%)',
                      onPressed: _resetZoom,
                    ),
                    IconButton(
                      icon: const Icon(Icons.remove),
                      tooltip: 'Zoom Out',
                      onPressed: _zoomOut,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// Renders tap targets for Edit Text mode, prioritizing active replacement
  /// records over the individual vector words they drew on top so tapping a
  /// replaced region always reopens its full text and saved formatting.
  List<Widget> _buildSelectTapTargets(
    List<PdfTextRun> runs,
    PdfPageInfo info,
    double w,
    double h,
  ) {
    final pageRecords = [
      for (final r in _replacements.values)
        if (r.originalRun.match.page == _pageIndex &&
            r.originalRun.isLine == _lineEditMode)
          r,
    ];
    bool coveredByReplacement(PdfTextRun run) {
      final a = run.match.rect;
      final aArea = a.width * a.height;
      if (aArea <= 0) return false;
      for (final rec in pageRecords) {
        final b = rec.originalRun.match.rect;
        final x0 = a.x > b.x ? a.x : b.x;
        final y0 = a.y > b.y ? a.y : b.y;
        final x1 = a.right < b.right ? a.right : b.right;
        final y1 = a.bottom < b.bottom ? a.bottom : b.bottom;
        if (x1 > x0 && y1 > y0) {
          final overlap = (x1 - x0) * (y1 - y0);
          if (overlap / aArea > 0.5) return true;
        }
      }
      return false;
    }

    return [
      for (final run in runs)
        if (!coveredByReplacement(run)) _buildTapTarget(run, info, w, h),
      for (final rec in pageRecords) _buildTapTarget(rec.originalRun, info, w, h),
    ];
  }

  Widget _buildTapTarget(
    PdfTextRun run,
    PdfPageInfo info,
    double w,
    double h,
  ) {
    final box = PdfService.mapRectToUpright(run.match.rect, info);
    final left = (box.left / info.effectiveWidth) * w;
    final top = (box.top / info.effectiveHeight) * h;
    final width = (box.width / info.effectiveWidth) * w;
    final height = (box.height / info.effectiveHeight) * h;

    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _isSaving ? null : () => _editExistingLine(run),
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(
              color: Theme.of(
                context,
              ).colorScheme.primary.withValues(alpha: 0.35),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPageNav(int total) => SafeArea(
    top: false,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          icon: const Icon(Icons.chevron_left),
          onPressed: _pageIndex > 0
              ? () {
                  setState(() {
                    _resetGesture();
                    _pageIndex--;
                    _selectedTextId = null;
                    _transformationController.value = Matrix4.identity();
                  });
                  _loadPage(_pageIndex);
                }
              : null,
        ),
        Text('Page ${_pageIndex + 1} of $total'),
        IconButton(
          icon: const Icon(Icons.chevron_right),
          onPressed: _pageIndex < total - 1
              ? () {
                  setState(() {
                    _resetGesture();
                    _pageIndex++;
                    _selectedTextId = null;
                    _transformationController.value = Matrix4.identity();
                  });
                  _loadPage(_pageIndex);
                }
              : null,
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Interactive Text Overlay Widget (With Opacity Support 2% to 100%)
// ---------------------------------------------------------------------------

class _InteractiveTextOverlay extends StatefulWidget {
  const _InteractiveTextOverlay({
    super.key,
    required this.element,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.zoomScale,
    required this.isSelected,
    required this.isMoveEnabled,
    required this.onSelect,
    required this.onUpdate,
    required this.onEditStart,
    required this.pageScale,
    required this.onDelete,
    required this.onOpenEditDialog,
  });

  final AddedTextElement element;
  final double canvasWidth;
  final double canvasHeight;
  final double zoomScale;
  final bool isSelected;
  final bool isMoveEnabled;
  final VoidCallback onSelect;
  final VoidCallback onUpdate;
  final VoidCallback onEditStart;
  final double pageScale;
  final VoidCallback onDelete;
  final VoidCallback onOpenEditDialog;

  @override
  State<_InteractiveTextOverlay> createState() =>
      _InteractiveTextOverlayState();
}

class _InteractiveTextOverlayState extends State<_InteractiveTextOverlay> {
  @override
  Widget build(BuildContext context) {
    final elem = widget.element;
    final w = widget.canvasWidth;
    final h = widget.canvasHeight;
    final isSelected = widget.isSelected;
    final isMoveEnabled = widget.isMoveEnabled;

    // Scale handle dots proportionally with font size so they don't obscure text
    final handleScale = (elem.fontSize / 18.0).clamp(0.5, 1.2);
    final dotSize = (14.0 * handleScale).clamp(8.0, 16.0);
    final handleOffset = -(8.0 * handleScale).clamp(5.0, 12.0);

    return Positioned(
      left: (elem.position.dx * w) - 16,
      top: (elem.position.dy * h) - 24,
      child: IgnorePointer(
        ignoring: !isMoveEnabled,
        child: GestureDetector(
          behavior: isMoveEnabled
              ? HitTestBehavior.opaque
              : HitTestBehavior.deferToChild,
          onTap: isMoveEnabled ? widget.onSelect : null,
          onDoubleTap: isMoveEnabled ? widget.onOpenEditDialog : null,
          onPanStart: isMoveEnabled ? (_) => widget.onEditStart() : null,
          onPanUpdate: isMoveEnabled
              ? (details) {
                  final newDx = (elem.position.dx + details.delta.dx / w).clamp(
                    0.0,
                    0.95,
                  );
                  final newDy = (elem.position.dy + details.delta.dy / h).clamp(
                    0.0,
                    0.95,
                  );
                  elem.position = Offset(newDx, newDy);
                  widget.onUpdate();
                }
              : null,
          child: Padding(
            padding: const EdgeInsets.only(
              left: 16,
              top: 24,
              right: 16,
              bottom: 16,
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // Main Text Box (With Opacity / Fade Support 2% to 100%).
                // When selected, enforce a minimum frame so Move/Delete/Resize
                // handles never overlap even on single-character text like "I",
                // while keeping the text anchored at its exact top-left origin.
                ConstrainedBox(
                  constraints: BoxConstraints(
                    minWidth: isSelected && isMoveEnabled ? 52.0 : 0.0,
                    minHeight: isSelected && isMoveEnabled ? 44.0 : 0.0,
                  ),
                  child: Align(
                    alignment: Alignment.topLeft,
                    widthFactor: 1.0,
                    heightFactor: 1.0,
                    child: Opacity(
                      opacity: elem.opacity.clamp(0.02, 1.0),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: (w * (1 - elem.position.dx)).clamp(1.0, w),
                        ),
                        child: Text(
                          elem.text,
                          textScaler: TextScaler.noScaling,
                          textDirection: TextDirection.ltr,
                          style: TextStyle(
                            inherit: false,
                            fontSize: elem.fontSize * widget.pageScale,
                            fontFamily: elem.fontFamily,
                            fontFamilyFallback: const [
                              'Carlito',
                              'LiberationSans',
                              'sans-serif',
                            ],
                            fontWeight: elem.isBold
                                ? FontWeight.bold
                                : FontWeight.normal,
                            fontStyle: elem.isItalic
                                ? FontStyle.italic
                                : FontStyle.normal,
                            color: elem.color,
                            backgroundColor: elem.bgColor,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

                if (isSelected && isMoveEnabled) ...[
                  // Top-Left Move Handle (Bold Blue Dot)
                  Positioned(
                    left: handleOffset,
                    top: handleOffset,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (_) => widget.onEditStart(),
                      onPanUpdate: (details) {
                        final newDx = (elem.position.dx + details.delta.dx / w)
                            .clamp(0.0, 0.95);
                        final newDy = (elem.position.dy + details.delta.dy / h)
                            .clamp(0.0, 0.95);
                        elem.position = Offset(newDx, newDy);
                        widget.onUpdate();
                      },
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        child: Container(
                          width: dotSize,
                          height: dotSize,
                          decoration: BoxDecoration(
                            color: const Color(0xFF1976D2), // Bold Blue
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.5),
                            boxShadow: const [
                              BoxShadow(
                                color: Colors.black26,
                                blurRadius: 3,
                                offset: Offset(0, 1),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Top-Right Delete Handle (Bold Red Dot)
                  Positioned(
                    right: handleOffset,
                    top: handleOffset,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onDelete,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        child: Container(
                          width: dotSize,
                          height: dotSize,
                          decoration: BoxDecoration(
                            color: const Color(0xFFD32F2F), // Bold Red
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.5),
                            boxShadow: const [
                              BoxShadow(
                                color: Colors.black26,
                                blurRadius: 3,
                                offset: Offset(0, 1),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Bottom-Right Resize Corner Handle (Bold Green Dot)
                  Positioned(
                    right: handleOffset,
                    bottom: handleOffset,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (_) => widget.onEditStart(),
                      onPanUpdate: (details) {
                        final scaleDelta =
                            ((details.delta.dx + details.delta.dy) /
                                widget.pageScale) *
                            0.35;
                        final newSize = (elem.fontSize + scaleDelta).clamp(
                          2.0,
                          120.0,
                        );
                        elem.fontSize = newSize;
                        widget.onUpdate();
                      },
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        child: Container(
                          width: dotSize,
                          height: dotSize,
                          decoration: BoxDecoration(
                            color: const Color(0xFF388E3C), // Bold Green
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.5),
                            boxShadow: const [
                              BoxShadow(
                                color: Colors.black26,
                                blurRadius: 3,
                                offset: Offset(0, 1),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Canvas Custom Painter (With Zoom Scale Compensation)
// ---------------------------------------------------------------------------

class _CanvasEditsPainter extends CustomPainter {
  _CanvasEditsPainter({
    required this.strokes,
    required this.pageWidth,
    this.currentStroke,
    this.previewRect,
    this.previewColor,
  });

  final List<DrawingStroke> strokes;
  final double pageWidth;
  final DrawingStroke? currentStroke;
  final Rect? previewRect;
  final Color? previewColor;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    for (final stroke in strokes) {
      _drawStroke(canvas, stroke, w, h);
    }

    if (currentStroke != null) {
      _drawStroke(canvas, currentStroke!, w, h);
    }

    if (previewRect != null && previewColor != null) {
      final r = previewRect!;
      canvas.drawRect(
        Rect.fromLTRB(r.left * w, r.top * h, r.right * w, r.bottom * h),
        Paint()..color = previewColor!.withValues(alpha: 0.7),
      );
    }
  }

  void _drawStroke(Canvas canvas, DrawingStroke stroke, double w, double h) {
    if (stroke.shape == BrushShape.rectangleBox && stroke.rectBox != null) {
      final r = stroke.rectBox!;
      canvas.drawRect(
        Rect.fromLTRB(r.left * w, r.top * h, r.right * w, r.bottom * h),
        Paint()..color = stroke.color,
      );
      return;
    }

    if (stroke.points.isEmpty) return;

    // Scale-compensated stroke width so brush size stays fine-grained when zoomed in
    final effectiveWidth =
        stroke.strokeWidth / stroke.zoomScale * w / pageWidth;

    final paint = Paint()
      ..color = stroke.color
      ..strokeWidth = effectiveWidth
      ..strokeCap = stroke.shape == BrushShape.circle
          ? StrokeCap.round
          : StrokeCap.square
      ..strokeJoin = stroke.shape == BrushShape.circle
          ? StrokeJoin.round
          : StrokeJoin.miter
      ..style = PaintingStyle.stroke;

    if (stroke.points.length == 1) {
      final p = stroke.points.first;
      final center = Offset(p.dx * w, p.dy * h);
      if (stroke.shape == BrushShape.square) {
        canvas.drawRect(
          Rect.fromCenter(
            center: center,
            width: effectiveWidth,
            height: effectiveWidth,
          ),
          Paint()..color = stroke.color,
        );
      } else {
        canvas.drawCircle(
          center,
          effectiveWidth / 2,
          Paint()..color = stroke.color,
        );
      }
    } else {
      for (var i = 0; i < stroke.points.length - 1; i++) {
        canvas.drawLine(
          Offset(stroke.points[i].dx * w, stroke.points[i].dy * h),
          Offset(stroke.points[i + 1].dx * w, stroke.points[i + 1].dy * h),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CanvasEditsPainter oldDelegate) => true;
}

class _ColorSwatchIcon extends StatelessWidget {
  const _ColorSwatchIcon({
    required this.color,
    this.label,
    this.isFill = false,
  });

  final Color color;
  final String? label;
  final bool isFill;

  @override
  Widget build(BuildContext context) {
    final isTransparent = color == Colors.transparent;
    final lum = isTransparent ? 1.0 : color.computeLuminance();
    final borderColor = lum > 0.75 ? Colors.grey.shade600 : Colors.grey.shade400;
    final fg = lum > 0.5 ? Colors.black87 : Colors.white;
    return Container(
      width: 26,
      height: 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isTransparent ? null : color,
        shape: BoxShape.circle,
        border: Border.all(color: borderColor, width: 1.5),
      ),
      child: isTransparent
          ? const Icon(Icons.block, size: 15, color: Colors.grey)
          : label != null
          ? Text(
              label!,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: fg,
              ),
            )
          : isFill
          ? Icon(Icons.format_color_fill, size: 14, color: fg)
          : null,
    );
  }
}

class _TextEditSheet extends StatefulWidget {
  const _TextEditSheet({
    required this.initialText,
    required this.initialSize,
    required this.builder,
  });
  final String initialText;
  final String initialSize;
  final Widget Function(
    BuildContext,
    TextEditingController,
    TextEditingController,
  )
  builder;

  @override
  State<_TextEditSheet> createState() => _TextEditSheetState();
}

class _TextEditSheetState extends State<_TextEditSheet> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialText,
  );
  late final TextEditingController _sizeController = TextEditingController(
    text: widget.initialSize,
  );

  @override
  void dispose() {
    _controller.dispose();
    _sizeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _controller, _sizeController);
}
