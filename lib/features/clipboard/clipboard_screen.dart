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
  Clip({String? id, required this.text, this.favorite = false, int? createdAt})
      : id = id ?? newId(),
        createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;
  Map<String, Object?> toMap() =>
      {'id': id, 'text': text, 'favorite': favorite ? 1 : 0, 'createdAt': createdAt};
  factory Clip.fromMap(Map<String, Object?> m) => Clip(
        id: m['id'] as String,
        text: m['text'] as String,
        favorite: (m['favorite'] as int? ?? 0) == 1,
        createdAt: m['createdAt'] as int,
      );
}

class ClipboardScreen extends StatefulWidget {
  const ClipboardScreen({super.key});
  @override
  State<ClipboardScreen> createState() => _ClipboardScreenState();
}

class _ClipboardScreenState extends State<ClipboardScreen> {
  final _dao = Dao<Clip>('clip', toMap: (c) => c.toMap(), fromMap: Clip.fromMap);
  List<Clip> _clips = [];
  String _search = '';
  bool _favoritesOnly = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _clips = await _dao.all(orderBy: 'favorite DESC, createdAt DESC');
    if (!mounted) return;
    setState(() => _loading = false);
  }

  List<Clip> get _filtered => _clips.where((c) {
        if (_favoritesOnly && !c.favorite) return false;
        return _search.isEmpty ||
            c.text.toLowerCase().contains(_search.toLowerCase());
      }).toList();

  Future<void> _saveCurrent() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Clipboard is empty')));
      }
      return;
    }
    await _dao.upsert(Clip(text: text));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Clipboard Manager'),
        actions: [
          IconButton(
            icon: Icon(_favoritesOnly ? Icons.star : Icons.star_border),
            onPressed: () => setState(() => _favoritesOnly = !_favoritesOnly),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _saveCurrent,
        icon: const Icon(Icons.content_paste_go),
        label: const Text('Save clipboard'),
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
                        hintText: 'Search clips', prefixIcon: Icon(Icons.search)),
                  ),
                ),
                Expanded(
                  child: _filtered.isEmpty
                      ? const EmptyState(
                          icon: Icons.content_paste,
                          title: 'No clips saved',
                          subtitle:
                              'Copy any text, then tap "Save clipboard" to store it here.')
                      : ListView(
                          padding: const EdgeInsets.only(bottom: 96),
                          children: _filtered.map((c) {
                            return Dismissible(
                              key: ValueKey(c.id),
                              direction: DismissDirection.endToStart,
                              background: Container(
                                color: Colors.red,
                                alignment: Alignment.centerRight,
                                padding: const EdgeInsets.only(right: 20),
                                child: const Icon(Icons.delete,
                                    color: Colors.white),
                              ),
                              onDismissed: (_) async {
                                final messenger =
                                    ScaffoldMessenger.of(context);
                                await _dao.delete(c.id);
                                _load();
                                messenger
                                  ..hideCurrentSnackBar()
                                  ..showSnackBar(SnackBar(
                                    content: const Text('Clip deleted'),
                                    action: SnackBarAction(
                                      label: 'Undo',
                                      onPressed: () async {
                                        await _dao.upsert(c);
                                        _load();
                                      },
                                    ),
                                  ));
                              },
                              child: ListTile(
                                title: Text(c.text,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis),
                                subtitle: Text(Fmt.dateTime(
                                    DateTime.fromMillisecondsSinceEpoch(
                                        c.createdAt))),
                                leading: IconButton(
                                  icon: Icon(c.favorite
                                      ? Icons.star
                                      : Icons.star_border),
                                  onPressed: () async {
                                    c.favorite = !c.favorite;
                                    await _dao.upsert(c);
                                    _load();
                                  },
                                ),
                                trailing: IconButton(
                                  icon: const Icon(Icons.copy),
                                  onPressed: () {
                                    Clipboard.setData(
                                        ClipboardData(text: c.text));
                                    ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                            content: Text('Copied')));
                                  },
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                ),
              ],
            ),
    );
  }
}
