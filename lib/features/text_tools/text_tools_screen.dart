import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class TextToolsScreen extends StatefulWidget {
  const TextToolsScreen({super.key});

  @override
  State<TextToolsScreen> createState() => _TextToolsScreenState();
}

class _TextToolsScreenState extends State<TextToolsScreen> {
  final _controller = TextEditingController();
  final List<String> _history = [];

  String get _text => _controller.text;

  int get _chars => _text.length;
  int get _charsNoSpaces => _text.replaceAll(RegExp(r'\s'), '').length;
  int get _words =>
      _text.trim().isEmpty ? 0 : _text.trim().split(RegExp(r'\s+')).length;
  int get _lines => _text.isEmpty ? 0 : _text.split('\n').length;
  int get _sentences =>
      _text.trim().isEmpty ? 0 : _text.split(RegExp(r'[.!?]+')).where((s) => s.trim().isNotEmpty).length;

  void _apply(String Function(String) transform) {
    final next = transform(_text);
    if (next == _text) return;
    _history.add(_text);
    setState(() => _controller.text = next);
  }

  void _clear() {
    if (_text.isEmpty) return;
    _history.add(_text);
    setState(() => _controller.clear());
  }

  void _undo() {
    if (_history.isEmpty) return;
    setState(() => _controller.text = _history.removeLast());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Text Tools')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _controller,
            maxLines: 8,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Your text',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _stat('Characters', _chars),
              _stat('No spaces', _charsNoSpaces),
              _stat('Words', _words),
              _stat('Lines', _lines),
              _stat('Sentences', _sentences),
            ],
          ),
          const SizedBox(height: 16),
          Text('Transform', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _btn('UPPERCASE', () => _apply((t) => t.toUpperCase())),
              _btn('lowercase', () => _apply((t) => t.toLowerCase())),
              _btn('Title Case', () => _apply(_titleCase)),
              _btn('Sentence case', () => _apply(_sentenceCase)),
              _btn('Trim lines', () => _apply(_trimLines)),
              _btn('Remove extra spaces',
                  () => _apply((t) => t.replaceAll(RegExp(r' +'), ' '))),
              _btn('Remove all spaces',
                  () => _apply((t) => t.replaceAll(RegExp(r'\s'), ''))),
              _btn('Remove blank lines', () => _apply(_removeBlankLines)),
              _btn('Remove duplicate lines', () => _apply(_dedupeLines)),
              _btn('Reverse', () => _apply((t) => t.split('').reversed.join())),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _history.isEmpty ? null : _undo,
                  icon: const Icon(Icons.undo_rounded),
                  label: const Text('Undo'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _text));
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Copied')));
                  },
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('Copy'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _clear,
                  icon: const Icon(Icons.clear_rounded),
                  label: const Text('Clear'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stat(String label, int value) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Text('$value',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }

  Widget _btn(String label, VoidCallback onTap) =>
      OutlinedButton(onPressed: onTap, child: Text(label));

  String _titleCase(String t) => t.split(' ').map((w) {
        if (w.isEmpty) return w;
        return w[0].toUpperCase() + w.substring(1).toLowerCase();
      }).join(' ');

  String _sentenceCase(String t) {
    final lower = t.toLowerCase();
    return lower.replaceAllMapped(
        RegExp(r'(^\s*\w)|([.!?]\s*\w)'), (m) => m.group(0)!.toUpperCase());
  }

  String _trimLines(String t) =>
      t.split('\n').map((l) => l.trim()).join('\n');

  String _removeBlankLines(String t) =>
      t.split('\n').where((l) => l.trim().isNotEmpty).join('\n');

  String _dedupeLines(String t) {
    final seen = <String>{};
    return t.split('\n').where((l) => seen.add(l)).join('\n');
  }
}
