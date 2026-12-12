import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/db/dao.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/vault/media_store.dart';
import '../../core/vault/picker_guard.dart';
import '../../core/vault/pin_lock.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/encrypted_image.dart';
import '../../core/widgets/media_viewer.dart';
import '../../core/widgets/pin_prompt.dart';

class Note {
  final String id;
  String title;
  String body;
  bool favorite;
  bool locked;
  bool isChecklist;
  int? color;
  List<String> images;
  int updatedAt;

  Note({
    String? id,
    this.title = '',
    this.body = '',
    this.favorite = false,
    this.locked = false,
    this.isChecklist = false,
    this.color,
    List<String>? images,
    int? updatedAt,
  })  : id = id ?? newId(),
        images = images ?? [],
        updatedAt = updatedAt ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'body': body,
        'favorite': favorite ? 1 : 0,
        'locked': locked ? 1 : 0,
        'isChecklist': isChecklist ? 1 : 0,
        'color': color,
        'images': images.isEmpty ? null : jsonEncode(images),
        'updatedAt': updatedAt,
      };

  factory Note.fromMap(Map<String, Object?> m) => Note(
        id: m['id'] as String,
        title: (m['title'] as String?) ?? '',
        body: (m['body'] as String?) ?? '',
        favorite: (m['favorite'] as int? ?? 0) == 1,
        locked: (m['locked'] as int? ?? 0) == 1,
        isChecklist: (m['isChecklist'] as int? ?? 0) == 1,
        color: m['color'] as int?,
        images: _decodeImages(m['images'] as String?),
        updatedAt: m['updatedAt'] as int,
      );

  static List<String> _decodeImages(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List).cast<String>();
    } catch (_) {
      return [];
    }
  }
}

class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key});

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  final _dao = Dao<Note>('note', toMap: (n) => n.toMap(), fromMap: Note.fromMap);
  List<Note> _notes = [];
  String _search = '';
  bool _favoritesOnly = false;
  bool _loading = true;

  static const noteColors = [
    null,
    0xFFFFF59D,
    0xFFFFCC80,
    0xFFF48FB1,
    0xFFCE93D8,
    0xFF90CAF9,
    0xFFA5D6A7,
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _notes = await _dao.all(orderBy: 'updatedAt DESC');
    if (!mounted) return;
    setState(() => _loading = false);
  }

  List<Note> get _filtered => _notes.where((n) {
        if (_favoritesOnly && !n.favorite) return false;
        if (_search.isEmpty) return true;
        return n.title.toLowerCase().contains(_search.toLowerCase()) ||
            (!n.locked && n.body.toLowerCase().contains(_search.toLowerCase()));
      }).toList();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notes'),
        actions: [
          IconButton(
            icon: Icon(_favoritesOnly ? Icons.star : Icons.star_border),
            tooltip: 'Favorites',
            onPressed: () => setState(() => _favoritesOnly = !_favoritesOnly),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _open(Note()),
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: TextField(
                    onChanged: (v) => setState(() => _search = v),
                    decoration: const InputDecoration(
                        hintText: 'Search notes',
                        prefixIcon: Icon(Icons.search)),
                  ),
                ),
                Expanded(
                  child: _filtered.isEmpty
                      ? const EmptyState(
                          icon: Icons.sticky_note_2_outlined,
                          title: 'No notes yet',
                          subtitle: 'Tap + to create your first note.')
                      : GridView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                            childAspectRatio: 0.85,
                          ),
                          itemCount: _filtered.length,
                          itemBuilder: (_, i) => _card(_filtered[i]),
                        ),
                ),
              ],
            ),
    );
  }

  Widget _card(Note n) {
    final color = n.color != null ? Color(n.color!) : null;
    return GestureDetector(
      onTap: () => _open(n),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color?.withValues(alpha: 0.5) ??
              Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    n.title.isEmpty ? '(Untitled)' : n.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                if (n.images.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.only(left: 2),
                    child: Icon(Icons.image_outlined, size: 15),
                  ),
                if (n.favorite) const Icon(Icons.star, size: 16, color: Colors.amber),
                if (n.locked) const Icon(Icons.lock, size: 16),
              ],
            ),
            const SizedBox(height: 6),
            Expanded(
              child: Text(
                n.locked ? '🔒 Locked note' : (n.isChecklist ? _checklistPreview(n.body) : n.body),
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 13),
              ),
            ),
            Text(Fmt.date(DateTime.fromMillisecondsSinceEpoch(n.updatedAt)),
                style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }

  String _checklistPreview(String body) => body
      .split('\n')
      .map((l) => l.startsWith('[x]')
          ? '☑ ${l.substring(3).trim()}'
          : (l.startsWith('[ ]') ? '☐ ${l.substring(3).trim()}' : l))
      .join('\n');

  Future<void> _open(Note note) async {
    if (note.locked) {
      if (!await PinLock.instance.isSet()) {
        // A locked note must never open freely; without an app PIN there is
        // nothing to verify against, so refuse and point the user to Settings.
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Set an app PIN in Settings to open locked notes')));
        return;
      }
      if (!mounted) return;
      final ok = await promptForPin(context, title: 'Enter PIN');
      if (!ok) return;
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _NoteEditor(note: note, dao: _dao),
      ),
    );
    _load();
  }

}

class _NoteEditor extends StatefulWidget {
  final Note note;
  final Dao<Note> dao;
  const _NoteEditor({required this.note, required this.dao});

  @override
  State<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<_NoteEditor> {
  late final _title = TextEditingController(text: widget.note.title);
  late final _body = TextEditingController(text: widget.note.body);
  late final Note _n = widget.note;
  bool _deleted = false;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // Don't resurrect a note the user just deleted.
    if (_deleted) return;
    final title = _title.text.trim();
    final body = _body.text;
    // Don't persist an empty note the user opened and backed out of — but an
    // image-only note is still worth keeping.
    if (title.isEmpty && body.trim().isEmpty && _n.images.isEmpty) return;
    _n.title = title;
    _n.body = body;
    _n.updatedAt = DateTime.now().millisecondsSinceEpoch;
    await widget.dao.upsert(_n);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Block the implicit pop so the save can finish before the route closes —
      // otherwise the caller's list reload can re-read the DB before the upsert
      // lands and show stale content. Pop manually once saved.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _save();
        if (context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Note'),
          actions: [
            IconButton(
              icon: const Icon(Icons.add_photo_alternate_outlined),
              tooltip: 'Attach image',
              onPressed: _attachImage,
            ),
            IconButton(
              icon: Icon(_n.favorite ? Icons.star : Icons.star_border),
              onPressed: () => setState(() => _n.favorite = !_n.favorite),
            ),
            IconButton(
              icon: Icon(_n.locked ? Icons.lock : Icons.lock_open),
              onPressed: () async {
                if (!_n.locked && !await PinLock.instance.isSet()) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Set an app PIN in Settings before locking notes',
                      ),
                    ),
                  );
                  return;
                }
                if (mounted) setState(() => _n.locked = !_n.locked);
              },
            ),
            PopupMenuButton<String>(
              onSelected: (v) async {
                if (v == 'checklist') {
                  setState(() => _n.isChecklist = !_n.isChecklist);
                } else if (v == 'delete') {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Delete note?'),
                      content: const Text(
                          'The note and its attached images will be '
                          'permanently deleted.'),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Cancel')),
                        FilledButton(
                            style: FilledButton.styleFrom(
                                backgroundColor: Colors.red),
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Delete')),
                      ],
                    ),
                  );
                  if (ok != true) return;
                  _deleted = true;
                  await widget.dao.delete(_n.id);
                  for (final ref in _n.images) {
                    await MediaStore.instance.deleteBlob(ref);
                  }
                  if (context.mounted) Navigator.pop(context);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                    value: 'checklist',
                    child: Text(_n.isChecklist
                        ? 'Switch to text'
                        : 'Switch to checklist')),
                const PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ],
        ),
        body: Column(
          children: [
            _colorBar(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _title,
                style: const TextStyle(
                    fontSize: 20, fontWeight: FontWeight.bold),
                decoration: const InputDecoration(
                    hintText: 'Title', border: InputBorder.none),
              ),
            ),
            if (_n.images.isNotEmpty) _imageStrip(),
            Expanded(
              child: _n.isChecklist
                  ? _ChecklistEditor(
                      body: _body,
                      onChanged: () => setState(() {}),
                    )
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: TextField(
                        controller: _body,
                        maxLines: null,
                        expands: true,
                        textAlignVertical: TextAlignVertical.top,
                        decoration: const InputDecoration(
                            hintText: 'Start writing…',
                            border: InputBorder.none),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _attachImage() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('Take photo'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    try {
      final picked = await PickerGuard.run(
          () => ImagePicker().pickImage(source: source, imageQuality: 70));
      if (picked == null) return;
      final ref = await MediaStore.instance.importFile(picked.path);
      // Persist immediately so the attachment survives even without a text edit.
      setState(() => _n.images.add(ref));
      _n.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await widget.dao.upsert(_n);
    } catch (_) {
      // Camera/gallery/encryption unavailable — ignore silently.
    }
  }

  Widget _imageStrip() {
    return SizedBox(
      height: 96,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: _n.images.length,
        separatorBuilder: (_, index) => const SizedBox(width: 8),
        itemBuilder: (_, i) => GestureDetector(
          onTap: () => showEncryptedImageViewer(context, _n.images, initialIndex: i),
          onLongPress: () async {
            final remove = await showDialog<bool>(
              context: context,
              builder: (_) => AlertDialog(
                title: const Text('Remove image?'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Remove')),
                ],
              ),
            );
            if (remove != true) return;
            final removed = _n.images[i];
            setState(() => _n.images.removeAt(i));
            _n.updatedAt = DateTime.now().millisecondsSinceEpoch;
            await widget.dao.upsert(_n);
            await MediaStore.instance.deleteBlob(removed);
          },
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 80,
              height: 80,
              child: EncryptedImage(
                mediaRef: _n.images[i],
                fit: BoxFit.cover,
                placeholder: const ColoredBox(
                  color: Colors.black12,
                  child: Icon(Icons.broken_image_outlined),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _colorBar() {
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          for (final c in _NotesScreenState.noteColors)
            Padding(
              padding: const EdgeInsets.all(6),
              child: GestureDetector(
                onTap: () => setState(() => _n.color = c),
                child: CircleAvatar(
                  radius: 14,
                  backgroundColor: c != null ? Color(c) : Colors.transparent,
                  child: _n.color == c
                      ? const Icon(Icons.check, size: 16)
                      : (c == null ? const Icon(Icons.format_color_reset, size: 16) : null),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Simple checklist editor backed by a plain-text body where each line is
/// `[ ] item` or `[x] item`.
class _ChecklistEditor extends StatefulWidget {
  final TextEditingController body;
  final VoidCallback onChanged;
  const _ChecklistEditor({required this.body, required this.onChanged});

  @override
  State<_ChecklistEditor> createState() => _ChecklistEditorState();
}

class _ChecklistEditorState extends State<_ChecklistEditor> {
  List<_Item> _items = [];

  @override
  void initState() {
    super.initState();
    _parse();
  }

  void _parse() {
    _items = widget.body.text
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .map((l) {
      if (l.startsWith('[x]')) return _Item(l.substring(3).trim(), true);
      if (l.startsWith('[ ]')) return _Item(l.substring(3).trim(), false);
      return _Item(l.trim(), false);
    }).toList();
  }

  void _sync() {
    widget.body.text = _items
        .map((i) => '[${i.done ? 'x' : ' '}] ${i.text}')
        .join('\n');
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      children: [
        for (var i = 0; i < _items.length; i++)
          Row(
            key: ObjectKey(_items[i]),
            children: [
              Checkbox(
                value: _items[i].done,
                onChanged: (v) => setState(() {
                  _items[i].done = v ?? false;
                  _sync();
                }),
              ),
              Expanded(
                child: TextFormField(
                  initialValue: _items[i].text,
                  onChanged: (v) {
                    _items[i].text = v;
                    _sync();
                  },
                  decoration: const InputDecoration(border: InputBorder.none),
                  style: TextStyle(
                    decoration: _items[i].done
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => setState(() {
                  _items.removeAt(i);
                  _sync();
                }),
              ),
            ],
          ),
        TextButton.icon(
          onPressed: () => setState(() {
            _items.add(_Item('', false));
            _sync();
          }),
          icon: const Icon(Icons.add),
          label: const Text('Add item'),
        ),
      ],
    );
  }
}

class _Item {
  String text;
  bool done;
  _Item(this.text, this.done);
}
