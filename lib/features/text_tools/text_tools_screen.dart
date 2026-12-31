import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/db/dao.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/widgets/empty_state.dart';

class Clip {
  final String id;
  String text;
  bool favorite;
  int createdAt;

  Clip({
    String? id,
    required this.text,
    this.favorite = false,
    int? createdAt,
  }) : id = id ?? newId(),
       createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, Object?> toMap() => {
    'id': id,
    'text': text,
    'favorite': favorite ? 1 : 0,
    'createdAt': createdAt,
  };

  factory Clip.fromMap(Map<String, Object?> m) => Clip(
    id: m['id'] as String,
    text: m['text'] as String,
    favorite: (m['favorite'] as int? ?? 0) == 1,
    createdAt: m['createdAt'] as int,
  );
}

/// Combined Text Tools & Clipboard Manager backed by the encrypted `clip`
/// table. Users can transform text, save snippets directly to Clipboard, or
/// send any saved clip back into Text Tools for inspection and editing.
class TextToolsScreen extends StatefulWidget {
  final Dao<Clip>? dao;

  const TextToolsScreen({super.key, this.dao});

  @override
  State<TextToolsScreen> createState() => _TextToolsScreenState();
}

class _TextToolsScreenState extends State<TextToolsScreen>
    with SingleTickerProviderStateMixin {
  late final _dao =
      widget.dao ??
      Dao<Clip>('clip', toMap: (c) => c.toMap(), fromMap: Clip.fromMap);
  late final TabController _tabController = TabController(length: 2, vsync: this);
  final _controller = TextEditingController();
  final _searchController = TextEditingController();
  final List<String> _history = [];

  List<Clip> _clips = [];
  String _search = '';
  bool _favoritesOnly = false;
  bool _loadingClips = true;

  @override
  void initState() {
    super.initState();
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _loadClips();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _controller.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadClips() async {
    try {
      _clips = await _dao.all(orderBy: 'favorite DESC, createdAt DESC');
    } catch (_) {
      // Allow Text Tools tab to remain usable in isolated widget tests without DB.
      _clips = [];
    }
    if (!mounted) return;
    setState(() => _loadingClips = false);
  }

  String get _text => _controller.text;

  int get _chars => _text.length;
  int get _charsNoSpaces => _text.replaceAll(RegExp(r'\s'), '').length;
  int get _words =>
      _text.trim().isEmpty ? 0 : _text.trim().split(RegExp(r'\s+')).length;
  int get _lines => _text.isEmpty ? 0 : _text.split('\n').length;
  int get _sentences => _text.trim().isEmpty
      ? 0
      : _text
            .split(RegExp(r'[.!?]+'))
            .where((s) => s.trim().isNotEmpty)
            .length;

  List<Clip> get _filteredClips => _clips.where((c) {
    if (_favoritesOnly && !c.favorite) return false;
    return _search.isEmpty ||
        c.text.toLowerCase().contains(_search.toLowerCase());
  }).toList();

  void _setText(String next) {
    if (next == _text) return;
    _history.add(_text);
    setState(() => _controller.text = next);
  }

  void _apply(String Function(String) transform) => _setText(transform(_text));

  void _clear() {
    if (_text.isEmpty) return;
    _history.add(_text);
    setState(() => _controller.clear());
  }

  void _undo() {
    if (_history.isEmpty) return;
    setState(() => _controller.text = _history.removeLast());
  }

  Future<void> _pasteIntoEditor() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Clipboard is empty')));
      return;
    }
    _setText(text);
  }

  Future<void> _saveEditorAsClip() async {
    final trimmed = _text.trim();
    if (trimmed.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Enter text to save')));
      return;
    }
    await _dao.upsert(Clip(text: trimmed));
    await _loadClips();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Saved to clipboard list')));
  }

  Future<void> _saveSystemClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Clipboard is empty')));
      return;
    }
    await _dao.upsert(Clip(text: text));
    await _loadClips();
  }

  void _openInTextTools(String text) {
    _setText(text);
    _tabController.animateTo(0);
  }

  Future<void> _showClipPreview(Clip clip) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(Fmt.dateTime(DateTime.fromMillisecondsSinceEpoch(clip.createdAt))),
        content: SingleChildScrollView(child: SelectableText(clip.text)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          TextButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              _openInTextTools(clip.text);
            },
            icon: const Icon(Icons.edit_note_rounded, size: 18),
            label: const Text('Text Tools'),
          ),
          FilledButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: clip.text));
              Navigator.pop(ctx);
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('Copied')));
            },
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Copy'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final onClipboardTab = _tabController.index == 1;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Text & Clipboard'),
        actions: [
          if (onClipboardTab)
            IconButton(
              tooltip: _favoritesOnly ? 'Show all clips' : 'Favorites only',
              icon: Icon(_favoritesOnly ? Icons.star : Icons.star_border),
              onPressed: () => setState(() => _favoritesOnly = !_favoritesOnly),
            ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: 'Text Tools', icon: Icon(Icons.text_fields_rounded)),
            Tab(text: 'Clipboard', icon: Icon(Icons.content_paste_rounded)),
          ],
        ),
      ),
      floatingActionButton: onClipboardTab
          ? FloatingActionButton.extended(
              onPressed: _saveSystemClipboard,
              icon: const Icon(Icons.content_paste_go),
              label: const Text('Save clipboard'),
            )
          : null,
      body: TabBarView(
        controller: _tabController,
        children: [_buildTextToolsTab(context), _buildClipboardTab(context)],
      ),
    );
  }

  Widget _buildTextToolsTab(BuildContext context) {
    return ListView(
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
            _btn(
              'Remove extra spaces',
              () => _apply((t) => t.replaceAll(RegExp(r' +'), ' ')),
            ),
            _btn(
              'Remove all spaces',
              () => _apply((t) => t.replaceAll(RegExp(r'\s'), '')),
            ),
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
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _pasteIntoEditor,
                icon: const Icon(Icons.content_paste_rounded),
                label: const Text('Paste'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _clear,
                icon: const Icon(Icons.clear_rounded),
                label: const Text('Clear'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: _text));
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('Copied')));
                },
                icon: const Icon(Icons.copy_rounded),
                label: const Text('Copy'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: _saveEditorAsClip,
                icon: const Icon(Icons.bookmark_add_outlined),
                label: const Text('Save clip'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildClipboardTab(BuildContext context) {
    if (_loadingClips) {
      return const Center(child: CircularProgressIndicator());
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            controller: _searchController,
            onChanged: (v) => setState(() => _search = v),
            decoration: InputDecoration(
              hintText: 'Search clips',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _search.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _search = '');
                      },
                    ),
            ),
          ),
        ),
        Expanded(
          child: _filteredClips.isEmpty
              ? const EmptyState(
                  icon: Icons.content_paste,
                  title: 'No clips saved',
                  subtitle:
                      'Copy any text and tap "Save clipboard", or save directly from Text Tools.',
                )
              : ListView(
                  padding: const EdgeInsets.only(bottom: 96),
                  children: _filteredClips.map((c) {
                    return Dismissible(
                      key: ValueKey(c.id),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        color: Colors.red,
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        child: const Icon(Icons.delete, color: Colors.white),
                      ),
                      onDismissed: (_) async {
                        final messenger = ScaffoldMessenger.of(context);
                        await _dao.delete(c.id);
                        _loadClips();
                        messenger
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            SnackBar(
                              content: const Text('Clip deleted'),
                              duration: const Duration(seconds: 5),
                              persist: false,
                              action: SnackBarAction(
                                label: 'Undo',
                                onPressed: () async {
                                  await _dao.upsert(c);
                                  _loadClips();
                                },
                              ),
                            ),
                          );
                      },
                      child: ListTile(
                        onTap: () => _showClipPreview(c),
                        title: Text(
                          c.text,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          Fmt.dateTime(
                            DateTime.fromMillisecondsSinceEpoch(c.createdAt),
                          ),
                        ),
                        leading: IconButton(
                          icon: Icon(
                            c.favorite ? Icons.star : Icons.star_border,
                          ),
                          onPressed: () async {
                            c.favorite = !c.favorite;
                            await _dao.upsert(c);
                            _loadClips();
                          },
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Edit in Text Tools',
                              icon: const Icon(Icons.edit_note_rounded),
                              onPressed: () => _openInTextTools(c.text),
                            ),
                            IconButton(
                              tooltip: 'Copy',
                              icon: const Icon(Icons.copy),
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: c.text));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Copied')),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
        ),
      ],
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
          Text(
            '$value',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }

  Widget _btn(String label, VoidCallback onTap) =>
      OutlinedButton(onPressed: onTap, child: Text(label));

  String _titleCase(String t) => t
      .split(' ')
      .map((w) {
        if (w.isEmpty) return w;
        return w[0].toUpperCase() + w.substring(1).toLowerCase();
      })
      .join(' ');

  String _sentenceCase(String t) {
    final lower = t.toLowerCase();
    return lower.replaceAllMapped(
      RegExp(r'(^\s*\w)|([.!?]\s*\w)'),
      (m) => m.group(0)!.toUpperCase(),
    );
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
