import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_manipulator/pdf_manipulator.dart'
    show PdfPageInfo, PdfRect, SearchResult;

import '../pdf_service.dart';
import '../widgets/pdf_busy.dart';
import '../widgets/pdf_result.dart';

// ---------------------------------------------------------------------------
// Enums & Models
// ---------------------------------------------------------------------------

enum EditorMode {
  selectText,
  addText,
  paintBrush,
  eyedropper,
}

enum BrushShape {
  circle,
  square,
  rectangleBox,
}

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
}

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
  final Map<int, List<SearchResult>> _lines = {};
  final Set<int> _loading = {};
  final Set<int> _failed = {};

  // Active Editor Settings
  EditorMode _activeMode = EditorMode.selectText;
  BrushShape _brushShape = BrushShape.circle;
  double _brushSize = 16.0;
  Color _selectedColor = Colors.white; // Default for erase/paint

  // Typography Settings
  String _selectedFontFamily = 'Roboto';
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

  // Per-page Redo Stacks
  final Map<int, List<DrawingStroke>> _pageRedoStrokes = {};
  final Map<int, List<AddedTextElement>> _pageRedoTextElements = {};

  // Current drawing stroke in progress
  DrawingStroke? _currentStroke;
  Offset? _rectStartPoint;
  Offset? _rectEndPoint;

  bool _isSaving = false;
  int _fileGen = 0;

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
  void dispose() {
    _transformationController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Load & Pick
  // ---------------------------------------------------------------------------

  Future<void> _pick() async {
    final file = await PdfService.instance.pickPdf();
    if (file == null || !mounted) return;
    final pages = await runPdfTask(
      context,
      () => PdfService.instance.pageInfos(file),
      message: 'Opening…',
    );
    if (pages == null || !mounted) return;
    setState(() {
      _file = file;
      _fileGen++;
      _sourceName = p.basename(file.path);
      _pages = pages;
      _pageIndex = 0;
      _images.clear();
      _lines.clear();
      _loading.clear();
      _failed.clear();
      _pageStrokes.clear();
      _pageTextElements.clear();
      _pageRedoStrokes.clear();
      _pageRedoTextElements.clear();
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
    final needLines = !_lines.containsKey(index);
    if (!needImage && !needLines) return;

    _loading.add(index);
    try {
      final results = await Future.wait<Object?>([
        if (needImage)
          PdfService.instance.renderPage(file, index, maxSize: 1600)
        else
          Future.value(),
        if (needLines)
          PdfService.instance.detectPageLines(file, index)
        else
          Future.value(),
      ]);
      if (!mounted || gen != _fileGen) return;
      setState(() {
        if (needImage) _images[index] = results[0] as Uint8List;
        if (needLines) _lines[index] = results[1] as List<SearchResult>;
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
      matrix.scale(1.3, 1.3);
      _transformationController.value = matrix;
    });
  }

  void _zoomOut() {
    setState(() {
      final matrix = _transformationController.value.clone();
      // ignore: deprecated_member_use
      matrix.scale(0.77, 0.77);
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

  void _clearRedoStack() {
    _pageRedoStrokes[_pageIndex]?.clear();
    _pageRedoTextElements[_pageIndex]?.clear();
  }

  void _undoLastEdit() {
    final strokes = _pageStrokes[_pageIndex];
    final texts = _pageTextElements[_pageIndex];

    setState(() {
      if (texts != null && texts.isNotEmpty) {
        final undoneText = texts.removeLast();
        _pageRedoTextElements.putIfAbsent(_pageIndex, () => []).add(undoneText);
        _selectedTextId = null;
      } else if (strokes != null && strokes.isNotEmpty) {
        final undoneStroke = strokes.removeLast();
        _pageRedoStrokes.putIfAbsent(_pageIndex, () => []).add(undoneStroke);
      }
    });
  }

  void _redoLastEdit() {
    final redoStrokes = _pageRedoStrokes[_pageIndex];
    final redoTexts = _pageRedoTextElements[_pageIndex];

    setState(() {
      if (redoTexts != null && redoTexts.isNotEmpty) {
        final textToRedo = redoTexts.removeLast();
        _pageTextElements.putIfAbsent(_pageIndex, () => []).add(textToRedo);
        _selectedTextId = textToRedo.id;
      } else if (redoStrokes != null && redoStrokes.isNotEmpty) {
        final strokeToRedo = redoStrokes.removeLast();
        _pageStrokes.putIfAbsent(_pageIndex, () => []).add(strokeToRedo);
      }
    });
  }

  void _clearPageEdits() {
    setState(() {
      _pageStrokes[_pageIndex]?.clear();
      _pageTextElements[_pageIndex]?.clear();
      _pageRedoStrokes[_pageIndex]?.clear();
      _pageRedoTextElements[_pageIndex]?.clear();
      _selectedTextId = null;
    });
  }

  // ---------------------------------------------------------------------------
  // Eyedropper & Auto Detection
  // ---------------------------------------------------------------------------

  Future<void> _handleEyedropperTap(Offset localPos, Size containerSize) async {
    final png = _images[_pageIndex];
    if (png == null) return;
    final color =
        await PdfService.sampleColorAtPoint(png, localPos, containerSize);
    if (!mounted) return;
    setState(() {
      _selectedColor = color;
      _textColor = color;
    });
    final hex = color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase();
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

  Future<void> _editExistingLine(SearchResult match) async {
    final png = _images[match.page];
    final info = _pages?[match.page];

    if (png != null && info != null) {
      final props = await PdfService.detectFontProperties(png, match.rect, info);
      if (mounted) {
        setState(() {
          _textBgColor = props.bg;
          _textColor = props.fg;
          _selectedFontSize = props.fontSize;
          _selectedIsBold = props.isBold;
        });
      }
    }

    if (!mounted) return;
    _showTextEditDialog(
      initialText: match.text,
      initialOpacity: 1.0,
      title: 'Edit Text',
      onSave: (newText, font, size, isBold, isItalic, opacity, fgColor, bgColor) async {
        if (newText.isEmpty || newText == match.text) return;
        await _applyTextReplacement(match, newText, fgColor, bgColor);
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
      onSave: (newText, font, size, isBold, isItalic, opacity, fgColor, bgColor) {
        if (newText.trim().isEmpty) return;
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
        );
        setState(() {
          _clearRedoStack();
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
    ) onSave,
  }) {
    final controller = TextEditingController(text: initialText);
    String font = _selectedFontFamily;
    double size = _selectedFontSize;
    bool bold = _selectedIsBold;
    bool italic = _selectedIsItalic;
    double opacity = initialOpacity;
    Color fg = _textColor;
    Color bg = _textBgColor;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                maxLines: 3,
                minLines: 1,
                style: TextStyle(
                  fontFamily: font,
                  fontSize: size.clamp(4.0, 36.0),
                  fontWeight: bold ? FontWeight.bold : FontWeight.normal,
                  fontStyle: italic ? FontStyle.italic : FontStyle.normal,
                  color: fg.withValues(alpha: opacity),
                ),
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  filled: bg != Colors.transparent,
                  fillColor: bg.withValues(alpha: opacity),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: font,
                      decoration: const InputDecoration(
                        labelText: 'Font',
                        contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'Roboto', child: Text('Sans-Serif (Roboto)')),
                        DropdownMenuItem(value: 'serif', child: Text('Serif')),
                        DropdownMenuItem(value: 'monospace', child: Text('Monospace')),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setModalState(() => font = val);
                          setState(() => _selectedFontFamily = val);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 110,
                    child: Row(
                      children: [
                        const Text('Size: '),
                        Expanded(
                          child: TextFormField(
                            initialValue: size.round().toString(),
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(isDense: true),
                            onChanged: (val) {
                              final parsed = double.tryParse(val);
                              if (parsed != null && parsed > 1) {
                                setModalState(() => size = parsed);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Fade / Opacity Slider (2% to 100%)
              Row(
                children: [
                  const Icon(Icons.opacity, size: 18),
                  const SizedBox(width: 6),
                  Text('Fade: ${(opacity * 100).round()}%',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  Expanded(
                    child: Slider(
                      value: opacity.clamp(0.02, 1.0),
                      min: 0.02,
                      max: 1.0,
                      divisions: 49,
                      label: '${(opacity * 100).round()}%',
                      onChanged: (val) {
                        setModalState(() => opacity = val);
                        setState(() => _selectedOpacity = val);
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
                    onSelected: (val) {
                      setModalState(() => italic = val);
                      setState(() => _selectedIsItalic = val);
                    },
                  ),
                  const Spacer(),
                  IconButton(
                    icon: Icon(Icons.format_color_text, color: fg),
                    tooltip: 'Text Color',
                    onPressed: () => _pickColorDialog((c) => setModalState(() => fg = c)),
                  ),
                  IconButton(
                    icon: Icon(Icons.format_color_fill,
                        color: bg == Colors.transparent ? Colors.grey : bg),
                    tooltip: 'Background Fill',
                    onPressed: () => _pickColorDialog((c) => setModalState(() => bg = c)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  onSave(controller.text, font, size, bold, italic, opacity, fg, bg);
                },
                child: const Text('Apply Text'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _pickColorDialog(ValueChanged<Color> onSelected) {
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
                  border: Border.all(color: Colors.grey),
                ),
                child: const Icon(Icons.clear, size: 20),
              ),
            ),
            for (final c in _presetColors)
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
                    border: Border.all(color: Colors.grey),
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
    SearchResult match,
    String newText,
    Color fg,
    Color bg,
  ) async {
    final file = _file;
    if (file == null) return;
    setState(() => _isSaving = true);
    try {
      final out = await PdfService.instance
          .replaceTextMatches(file, [match], newText);
      if (!mounted) return;
      setState(() {
        _file = out;
        _fileGen++;
        _images.remove(match.page);
        _lines.remove(match.page);
      });
      await _loadPage(match.page);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save text: $e')),
        );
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

    final rawW = info.width;
    final rawH = info.height;
    final scale = 2.0;

    final canvasW = (rawW * scale).ceil();
    final canvasH = (rawH * scale).ceil();

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, canvasW.toDouble(), canvasH.toDouble()));

    final ew = info.effectiveWidth;
    final eh = info.effectiveHeight;

    final rotation = info.rotation % 360;
    canvas.save();
    if (rotation == 90) {
      canvas.scale(scale);
      canvas.translate(0, rawH);
      canvas.rotate(-3.141592653589793 / 2);
      canvas.scale(rawW / ew, rawH / eh);
    } else if (rotation == 180) {
      canvas.scale(scale);
      canvas.translate(rawW, rawH);
      canvas.rotate(3.141592653589793);
    } else if (rotation == 270) {
      canvas.scale(scale);
      canvas.translate(rawW, 0);
      canvas.rotate(3.141592653589793 / 2);
      canvas.scale(rawH / ew, rawW / eh);
    } else {
      canvas.scale(scale);
    }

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
          canvas.drawCircle(
            Offset(p.dx * ew, p.dy * eh),
            effectiveWidth / 2,
            Paint()..color = stroke.color,
          );
        } else {
          for (var i = 0; i < stroke.points.length - 1; i++) {
            canvas.drawLine(
              Offset(stroke.points[i].dx * ew, stroke.points[i].dy * eh),
              Offset(stroke.points[i + 1].dx * ew, stroke.points[i + 1].dy * eh),
              paint,
            );
          }
        }
      }
    }

    // Draw text elements in upright coordinate space with auto-wrapping & fade opacity
    for (final elem in textElems) {
      final startX = elem.position.dx * ew;
      final startY = elem.position.dy * eh;
      final maxTextWidth = (ew - startX).clamp(20.0, ew);

      final effectiveColor = elem.color.withValues(alpha: elem.color.a * elem.opacity);
      final effectiveBgColor = elem.bgColor != Colors.transparent
          ? elem.bgColor.withValues(alpha: elem.bgColor.a * elem.opacity)
          : Colors.transparent;

      final tp = TextPainter(
        text: TextSpan(
          text: elem.text,
          style: TextStyle(
            color: effectiveColor,
            fontSize: elem.fontSize,
            fontFamily: elem.fontFamily,
            fontWeight: elem.isBold ? FontWeight.bold : FontWeight.normal,
            fontStyle: elem.isItalic ? FontStyle.italic : FontStyle.normal,
            backgroundColor:
                effectiveBgColor != Colors.transparent ? effectiveBgColor : null,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: maxTextWidth);

      tp.paint(canvas, Offset(startX, startY));
    }

    canvas.restore();

    final picture = recorder.endRecording();
    final img = await picture.toImage(canvasW, canvasH);
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    final pngBytes = byteData!.buffer.asUint8List();

    final fullRawRect = PdfRect(
      x: 0,
      y: 0,
      width: rawW,
      height: rawH,
    );

    return await PdfService.instance.stampImagePatch(
      inputPdf,
      pageIdx,
      pngBytes,
      fullRawRect,
    );
  }

  Future<void> _burnAllCanvasEdits() async {
    final file = _file;
    if (file == null) return;

    final strokes = _pageStrokes[_pageIndex] ?? [];
    final textElems = _pageTextElements[_pageIndex] ?? [];
    if (strokes.isEmpty && textElems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No new edits on this page to save.')),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final out = await _burnPageEdits(file, _pageIndex);
      if (!mounted) return;
      setState(() {
        _file = out;
        _fileGen++;
        _pageStrokes[_pageIndex]?.clear();
        _pageTextElements[_pageIndex]?.clear();
        _pageRedoStrokes[_pageIndex]?.clear();
        _pageRedoTextElements[_pageIndex]?.clear();
        _selectedTextId = null;
        _images.remove(_pageIndex);
      });

      await _loadPage(_pageIndex);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Edits applied & saved to PDF!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to apply edits: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _export() async {
    var file = _file;
    if (file == null) return;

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
          _file = file;
          _fileGen++;
          _pageStrokes.clear();
          _pageTextElements.clear();
          _pageRedoStrokes.clear();
          _pageRedoTextElements.clear();
          _selectedTextId = null;
          _images.clear();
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
    final hasRedoEdits =
        (_pageRedoStrokes[_pageIndex]?.isNotEmpty ?? false) ||
        (_pageRedoTextElements[_pageIndex]?.isNotEmpty ?? false);

    return Scaffold(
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
            icon: const Icon(Icons.undo),
            tooltip: 'Undo last edit',
            onPressed: hasPendingEdits ? _undoLastEdit : null,
          ),
          IconButton(
            icon: const Icon(Icons.redo),
            tooltip: 'Redo edit',
            onPressed: hasRedoEdits ? _redoLastEdit : null,
          ),
          if (hasPendingEdits || hasRedoEdits)
            IconButton(
              icon: const Icon(Icons.clear_all),
              tooltip: 'Clear page edits',
              onPressed: _clearPageEdits,
            ),
          IconButton(
            icon: Icon(
              Icons.check_circle,
              color: hasPendingEdits ? scheme.primary : null,
            ),
            tooltip: 'Apply & Save Page Edits',
            onPressed: _isSaving ? null : _burnAllCanvasEdits,
          ),
          if (_file != null)
            IconButton(
              icon: const Icon(Icons.ios_share),
              tooltip: 'Export PDF',
              onPressed: _export,
            ),
          if (_file != null)
            IconButton(
              icon: const Icon(Icons.folder_open),
              tooltip: 'Open PDF',
              onPressed: _pick,
            ),
        ],
      ),
      body: pages == null
          ? _buildEmptyState(scheme)
          : Column(
              children: [
                if (_isSaving) const LinearProgressIndicator(minHeight: 3),
                _buildModeSelectorBar(scheme),
                Expanded(child: _buildPageCanvas()),
                _buildBottomToolControls(scheme),
                if (pages.length > 1) _buildPageNav(pages.length),
              ],
            ),
    );
  }

  Widget _buildEmptyState(ColorScheme scheme) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.edit_note_rounded,
                size: 64, color: scheme.primary.withValues(alpha: 0.6)),
            const SizedBox(height: 16),
            Text('Pick a PDF to edit, paint, or add text',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _pick,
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
    return InkWell(
      onTap: () => setState(() {
        _activeMode = mode;
        if (mode != EditorMode.addText) _selectedTextId = null;
      }),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
              color: selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
            ),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                color: selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomToolControls(ColorScheme scheme) {
    final currentTextElements = _pageTextElements[_pageIndex] ?? [];
    AddedTextElement? selectedElem;
    if (_selectedTextId != null && _activeMode == EditorMode.addText) {
      try {
        selectedElem = currentTextElements.firstWhere((e) => e.id == _selectedTextId);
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
                      initialOpacity: elem.opacity,
                      title: 'Edit Added Text',
                      onSave: (newText, font, size, isBold, isItalic, opacity, fg, bg) {
                        setState(() {
                          elem.text = newText;
                          elem.fontFamily = font;
                          elem.fontSize = size;
                          elem.isBold = isBold;
                          elem.isItalic = isItalic;
                          elem.opacity = opacity;
                          elem.color = fg;
                          elem.bgColor = bg;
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
                      elem.fontSize = (elem.fontSize - 1).clamp(2.0, 120.0);
                    });
                  },
                ),
                Expanded(
                  child: Slider(
                    value: elem.fontSize.clamp(2.0, 120.0),
                    min: 2,
                    max: 120,
                    onChanged: (val) {
                      setState(() => elem.fontSize = val);
                    },
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.add_circle_outline, size: 20),
                  onPressed: () {
                    setState(() {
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
                const Text('Shape: ', style: TextStyle(fontWeight: FontWeight.bold)),
                SegmentedButton<BrushShape>(
                  segments: const [
                    ButtonSegment(
                        value: BrushShape.circle,
                        icon: Icon(Icons.circle, size: 16),
                        label: Text('Circle')),
                    ButtonSegment(
                        value: BrushShape.square,
                        icon: Icon(Icons.square, size: 16),
                        label: Text('Square')),
                    ButtonSegment(
                        value: BrushShape.rectangleBox,
                        icon: Icon(Icons.crop_landscape, size: 16),
                        label: Text('Box Fill')),
                  ],
                  selected: {_brushShape},
                  onSelectionChanged: (val) {
                    setState(() => _brushShape = val.first);
                  },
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
                for (final c in _presetColors.take(5))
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
                          color: _selectedColor == c ? scheme.primary : Colors.grey,
                          width: _selectedColor == c ? 3.0 : 1.0,
                        ),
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

    return const SizedBox.shrink();
  }

  Widget _buildPageCanvas() {
    final pages = _pages;
    if (pages == null) return const SizedBox.shrink();

    final info = pages[_pageIndex];
    final image = _images[_pageIndex];
    final lines = _lines[_pageIndex];

    if (image == null || lines == null) {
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
    final currentZoom = _transformationController.value.getMaxScaleOnAxis().clamp(1.0, 10.0);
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
              panEnabled: _activeMode != EditorMode.paintBrush || _activePointers.length > 1,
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
                          _activePointers.add(event.pointer);
                          if (_activePointers.length == 1 && _activeMode == EditorMode.paintBrush) {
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
                                strokeWidth: _brushSize,
                                zoomScale: currentZoom,
                                shape: _brushShape,
                              );
                              _pageStrokes.putIfAbsent(_pageIndex, () => []).add(_currentStroke!);
                            }
                            setState(() {
                              _clearRedoStack();
                            });
                          }
                        },
                        onPointerMove: (event) {
                          if (_activePointers.length == 1 && _activeMode == EditorMode.paintBrush) {
                            final fracPos = Offset(
                              (event.localPosition.dx / w).clamp(0.0, 1.0),
                              (event.localPosition.dy / h).clamp(0.0, 1.0),
                            );
                            if (_brushShape == BrushShape.rectangleBox) {
                              setState(() => _rectEndPoint = fracPos);
                            } else if (_currentStroke != null) {
                              setState(() => _currentStroke!.points.add(fracPos));
                            }
                          }
                        },
                        onPointerUp: (event) {
                          _activePointers.remove(event.pointer);
                          if (_activePointers.isEmpty && _activeMode == EditorMode.paintBrush) {
                            if (_brushShape == BrushShape.rectangleBox &&
                                _rectStartPoint != null &&
                                _rectEndPoint != null) {
                              final rect = Rect.fromPoints(_rectStartPoint!, _rectEndPoint!);
                              _pageStrokes.putIfAbsent(_pageIndex, () => []).add(
                                    DrawingStroke(
                                      points: [],
                                      color: _selectedColor,
                                      strokeWidth: 0,
                                      shape: BrushShape.rectangleBox,
                                      rectBox: rect,
                                    ),
                                  );
                              _rectStartPoint = null;
                              _rectEndPoint = null;
                            }
                            _currentStroke = null;
                            setState(() {
                              _clearRedoStack();
                            });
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
                          onTapDown: (details) {
                            if (_activeMode == EditorMode.eyedropper) {
                              _handleEyedropperTap(details.localPosition, containerSize);
                            } else if (_activeMode == EditorMode.addText) {
                              final fracX = details.localPosition.dx / w;
                              final fracY = details.localPosition.dy / h;

                              AddedTextElement? tappedElem;
                              for (final elem in textElems.reversed) {
                                final boxW = (elem.text.length * elem.fontSize * 0.6) / w;
                                final boxH = (elem.fontSize * 1.5) / h;
                                if (fracX >= elem.position.dx - 0.04 &&
                                    fracX <= elem.position.dx + boxW + 0.04 &&
                                    fracY >= elem.position.dy - 0.04 &&
                                    fracY <= elem.position.dy + boxH + 0.04) {
                                  tappedElem = elem;
                                  break;
                                }
                              }

                              if (tappedElem != null) {
                                setState(() => _selectedTextId = tappedElem!.id);
                              } else {
                                _addNewTextAt(details.localPosition, containerSize);
                              }
                            } else {
                              setState(() => _selectedTextId = null);
                            }
                          },
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.memory(image, fit: BoxFit.fill),

                              if (_activeMode == EditorMode.selectText)
                                for (final line in lines)
                                  _buildTapTarget(line, info, w, h),

                              CustomPaint(
                                size: Size(w, h),
                                painter: _CanvasEditsPainter(
                                  strokes: strokes,
                                  currentStroke: _currentStroke,
                                  previewRect: _rectStartPoint != null &&
                                          _rectEndPoint != null
                                      ? Rect.fromPoints(
                                          _rectStartPoint!, _rectEndPoint!)
                                      : null,
                                  previewColor: _selectedColor,
                                ),
                              ),

                              // Added Text Overlays (With Opacity Support 2% to 100%)
                              for (final elem in textElems)
                                _InteractiveTextOverlay(
                                  element: elem,
                                  canvasWidth: w,
                                  canvasHeight: h,
                                  zoomScale: currentZoom,
                                  isSelected: isAddTextMode && _selectedTextId == elem.id,
                                  isMoveEnabled: isAddTextMode,
                                  onSelect: () {
                                    if (isAddTextMode) {
                                      setState(() => _selectedTextId = elem.id);
                                    }
                                  },
                                  onUpdate: () => setState(() {}),
                                  onDelete: () {
                                    setState(() {
                                      textElems.remove(elem);
                                      _pageRedoTextElements.putIfAbsent(_pageIndex, () => []).add(elem);
                                      _selectedTextId = null;
                                    });
                                  },
                                  onOpenEditDialog: () {
                                    _showTextEditDialog(
                                      initialText: elem.text,
                                      initialOpacity: elem.opacity,
                                      title: 'Edit Added Text',
                                      onSave: (newText, font, size, isBold, isItalic, opacity, fg, bg) {
                                        setState(() {
                                          elem.text = newText;
                                          elem.fontFamily = font;
                                          elem.fontSize = size;
                                          elem.isBold = isBold;
                                          elem.isItalic = isItalic;
                                          elem.opacity = opacity;
                                          elem.color = fg;
                                          elem.bgColor = bg;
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
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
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

  Widget _buildTapTarget(
    SearchResult line,
    PdfPageInfo info,
    double w,
    double h,
  ) {
    final box = PdfService.mapRectToUpright(line.rect, info);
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
        onTap: () => _editExistingLine(line),
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(
              color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.35),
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
    required this.element,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.zoomScale,
    required this.isSelected,
    required this.isMoveEnabled,
    required this.onSelect,
    required this.onUpdate,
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
  final VoidCallback onDelete;
  final VoidCallback onOpenEditDialog;

  @override
  State<_InteractiveTextOverlay> createState() => _InteractiveTextOverlayState();
}

class _InteractiveTextOverlayState extends State<_InteractiveTextOverlay> {
  @override
  Widget build(BuildContext context) {
    final elem = widget.element;
    final w = widget.canvasWidth;
    final h = widget.canvasHeight;
    final isSelected = widget.isSelected;
    final isMoveEnabled = widget.isMoveEnabled;
    final currentZoom = widget.zoomScale.clamp(1.0, 10.0);

    // Scale handle dots proportionally with font size so they don't obscure text
    final handleScale = (elem.fontSize / 18.0).clamp(0.5, 1.2);
    final dotSize = (14.0 * handleScale).clamp(8.0, 16.0);
    final handleOffset = -(8.0 * handleScale).clamp(5.0, 12.0);

    return Positioned(
      left: (elem.position.dx * w) - 16,
      top: (elem.position.dy * h) - 24,
      child: GestureDetector(
        behavior: isMoveEnabled ? HitTestBehavior.opaque : HitTestBehavior.deferToChild,
        onTap: isMoveEnabled ? widget.onSelect : null,
        onDoubleTap: isMoveEnabled ? widget.onOpenEditDialog : null,
        onPanUpdate: isMoveEnabled
            ? (details) {
                final newDx = (elem.position.dx + (details.delta.dx / currentZoom) / w).clamp(0.0, 0.95);
                final newDy = (elem.position.dy + (details.delta.dy / currentZoom) / h).clamp(0.0, 0.95);
                elem.position = Offset(newDx, newDy);
                widget.onUpdate();
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.only(left: 16, top: 24, right: 16, bottom: 16),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Main Text Box (With Opacity / Fade Support 2% to 100%)
              Opacity(
                opacity: elem.opacity.clamp(0.02, 1.0),
                child: Container(
                  decoration: BoxDecoration(
                    color: elem.bgColor,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Text(
                    elem.text,
                    style: TextStyle(
                      fontSize: elem.fontSize,
                      fontFamily: elem.fontFamily,
                      fontWeight: elem.isBold ? FontWeight.bold : FontWeight.normal,
                      fontStyle: elem.isItalic ? FontStyle.italic : FontStyle.normal,
                      color: elem.color,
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
                    onPanUpdate: (details) {
                      final newDx = (elem.position.dx + (details.delta.dx / currentZoom) / w).clamp(0.0, 0.95);
                      final newDy = (elem.position.dy + (details.delta.dy / currentZoom) / h).clamp(0.0, 0.95);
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
                            BoxShadow(color: Colors.black26, blurRadius: 3, offset: Offset(0, 1))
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
                            BoxShadow(color: Colors.black26, blurRadius: 3, offset: Offset(0, 1))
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
                    onPanUpdate: (details) {
                      final scaleDelta = ((details.delta.dx + details.delta.dy) / currentZoom) * 0.35;
                      final newSize = (elem.fontSize + scaleDelta).clamp(2.0, 120.0);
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
                            BoxShadow(color: Colors.black26, blurRadius: 3, offset: Offset(0, 1))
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
    );
  }
}

// ---------------------------------------------------------------------------
// Canvas Custom Painter (With Zoom Scale Compensation)
// ---------------------------------------------------------------------------

class _CanvasEditsPainter extends CustomPainter {
  _CanvasEditsPainter({
    required this.strokes,
    this.currentStroke,
    this.previewRect,
    this.previewColor,
  });

  final List<DrawingStroke> strokes;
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
      canvas.drawCircle(
        Offset(p.dx * w, p.dy * h),
        effectiveWidth / 2,
        Paint()..color = stroke.color,
      );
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
