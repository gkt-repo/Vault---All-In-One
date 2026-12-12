import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/db/dao.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/vault/media_store.dart';
import '../../core/vault/picker_guard.dart';
import '../../core/vault/pin_lock.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/pin_prompt.dart';

/// Category buckets by file extension, used to pick a display icon.
const _categories = <String, List<String>>{
  'Images': ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic'],
  'Documents': ['pdf', 'doc', 'docx', 'txt', 'xls', 'xlsx', 'ppt', 'pptx'],
  'Audio': ['mp3', 'wav', 'm4a', 'aac', 'ogg', 'flac'],
  'Video': ['mp4', 'mkv', 'avi', 'mov', 'webm'],
  'Archives': ['zip', 'rar', '7z', 'tar', 'gz'],
};

String _categoryOf(String name) {
  final parts = name.split('.');
  if (parts.length < 2) return 'Other';
  final ext = parts.last.toLowerCase();
  for (final entry in _categories.entries) {
    if (entry.value.contains(ext)) return entry.key;
  }
  return 'Other';
}

IconData _iconOf(String? category) {
  switch (category) {
    case 'Images':
      return Icons.image;
    case 'Documents':
      return Icons.description;
    case 'Audio':
      return Icons.audiotrack;
    case 'Video':
      return Icons.movie;
    case 'Archives':
      return Icons.folder_zip;
    default:
      return Icons.insert_drive_file;
  }
}

String _formatSize(int? bytes) {
  if (bytes == null) return '';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(1)} GB';
}

class VaultItem {
  final String id;
  String? parentId;
  String name;
  bool isFolder;
  String? ref;
  String? mime;
  int? size;
  int createdAt;

  VaultItem({
    String? id,
    this.parentId,
    required this.name,
    this.isFolder = false,
    this.ref,
    this.mime,
    this.size,
    int? createdAt,
  })  : id = id ?? newId(),
        createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, Object?> toMap() => {
        'id': id,
        'parentId': parentId,
        'name': name,
        'isFolder': isFolder ? 1 : 0,
        'ref': ref,
        'mime': mime,
        'size': size,
        'createdAt': createdAt,
      };

  factory VaultItem.fromMap(Map<String, Object?> m) => VaultItem(
        id: m['id'] as String,
        parentId: m['parentId'] as String?,
        name: m['name'] as String,
        isFolder: (m['isFolder'] as int) == 1,
        ref: m['ref'] as String?,
        mime: m['mime'] as String?,
        size: m['size'] as int?,
        createdAt: m['createdAt'] as int,
      );
}

class VaultScreen extends StatefulWidget {
  const VaultScreen({super.key});
  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> {
  final _dao = Dao<VaultItem>('vault_item',
      toMap: (v) => v.toMap(), fromMap: VaultItem.fromMap);

  final List<({String id, String name})> _stack = [];
  List<VaultItem> _items = [];
  String _search = '';
  bool _loading = true;
  bool _unlocked = false;
  bool _busy = false;

  String? get _currentParentId => _stack.isEmpty ? null : _stack.last.id;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    // PIN gate: if a PIN is set, require it before showing vault contents.
    if (await PinLock.instance.isSet()) {
      if (!mounted) return;
      final ok = await promptForPin(context, title: 'Enter app PIN');
      if (!ok) {
        if (mounted) Navigator.pop(context);
        return;
      }
    }
    _unlocked = true;
    await _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final parentId = _currentParentId;
    _items = await _dao.all(
      where: parentId == null ? 'parentId IS NULL' : 'parentId = ?',
      whereArgs: parentId == null ? null : [parentId],
      orderBy: 'isFolder DESC, name COLLATE NOCASE ASC',
    );
    if (mounted) setState(() => _loading = false);
  }

  List<VaultItem> get _filtered => _items.where((i) {
        if (_search.isEmpty) return true;
        return i.name.toLowerCase().contains(_search.toLowerCase());
      }).toList();

  Future<void> _enterFolder(VaultItem folder) async {
    setState(() => _stack.add((id: folder.id, name: folder.name)));
    await _load();
  }

  Future<void> _goBack() async {
    setState(() => _stack.removeLast());
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (!_unlocked) {
      return const Scaffold(body: Center(child: Icon(Icons.lock, size: 48)));
    }
    return PopScope(
      canPop: _stack.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _stack.isNotEmpty) _goBack();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_stack.isEmpty ? 'Private Vault' : _stack.last.name),
          leading: _stack.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: _goBack,
                ),
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: _busy ? null : _showAddMenu,
          child: _busy
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.add),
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
                          hintText: 'Search this folder',
                          prefixIcon: Icon(Icons.search)),
                    ),
                  ),
                  Expanded(
                    child: _filtered.isEmpty
                        ? const EmptyState(
                            icon: Icons.security_rounded,
                            title: 'Nothing here yet',
                            subtitle:
                                'Add any file or folder — it stays encrypted and PIN-protected.',
                          )
                        : ListView(
                            padding: const EdgeInsets.only(bottom: 96),
                            children: _filtered
                                .map((i) => _itemTile(i))
                                .toList(),
                          ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _itemTile(VaultItem item) {
    return ListTile(
      leading: CircleAvatar(
        child: Icon(item.isFolder ? Icons.folder : _iconOf(item.mime)),
      ),
      title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: item.isFolder
          ? null
          : Text([
              if (item.size != null) _formatSize(item.size),
              Fmt.date(DateTime.fromMillisecondsSinceEpoch(item.createdAt)),
            ].join(' • ')),
      trailing: PopupMenuButton<String>(
        onSelected: (v) => _onItemAction(v, item),
        itemBuilder: (_) => [
          if (!item.isFolder)
            const PopupMenuItem(value: 'open', child: Text('Open / Share')),
          const PopupMenuItem(value: 'rename', child: Text('Rename')),
          const PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      ),
      onTap: () => item.isFolder ? _enterFolder(item) : _openFile(item),
    );
  }

  Future<void> _onItemAction(String action, VaultItem item) async {
    switch (action) {
      case 'open':
        await _openFile(item);
        break;
      case 'rename':
        await _rename(item);
        break;
      case 'delete':
        await _delete(item);
        break;
    }
  }

  Future<void> _rename(VaultItem item) async {
    final controller = TextEditingController(text: item.name);
    final name = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Rename'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: const Text('Save')),
        ],
      ),
    ).whenComplete(() => Future<void>.delayed(
        const Duration(milliseconds: 200), controller.dispose));
    if (name == null || name.isEmpty) return;
    item.name = name;
    await _dao.upsert(item);
    _load();
  }

  Future<void> _delete(VaultItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(item.isFolder ? 'Delete folder?' : 'Delete file?'),
        content: Text(item.isFolder
            ? '"${item.name}" and everything inside it will be permanently deleted.'
            : '"${item.name}" will be permanently deleted.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true) return;
    if (item.isFolder) {
      await _deleteFolderRecursive(item.id);
    } else {
      if (item.ref != null) await MediaStore.instance.deleteBlob(item.ref!);
      await _dao.delete(item.id);
    }
    _load();
  }

  Future<void> _deleteFolderRecursive(String folderId) async {
    final children = await _dao.all(where: 'parentId = ?', whereArgs: [folderId]);
    for (final child in children) {
      if (child.isFolder) {
        await _deleteFolderRecursive(child.id);
      } else {
        if (child.ref != null) await MediaStore.instance.deleteBlob(child.ref!);
        await _dao.delete(child.id);
      }
    }
    await _dao.delete(folderId);
  }

  /// Decrypt the file to a temporary, auto-purged plaintext copy and hand it
  /// off to the OS to open. [MediaStore] wipes it when the session locks.
  Future<void> _openFile(VaultItem item) async {
    final ref = item.ref;
    if (ref == null) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final tmpDir = await getTemporaryDirectory();
      final handoffDir = p.join(tmpDir.path, 'vault_handoff');
      final file = await MediaStore.instance.openTemp(ref, tempDir: handoffDir);
      if (file == null) {
        messenger.showSnackBar(
            const SnackBar(content: Text('Could not open this file')));
        return;
      }
      // Guarded: the share sheet pauses the app like a picker, which would
      // otherwise lock the session and wipe this decrypted handoff file mid-share.
      await PickerGuard.run(() => Share.shareXFiles([XFile(file.path)]));
    } catch (_) {
      messenger.showSnackBar(
          const SnackBar(content: Text('Could not open this file')));
    }
  }

  Future<void> _showAddMenu() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.upload_file),
              title: const Text('Add files'),
              onTap: () => Navigator.pop(context, 'files'),
            ),
            ListTile(
              leading: const Icon(Icons.create_new_folder_outlined),
              title: const Text('New folder'),
              onTap: () => Navigator.pop(context, 'new_folder'),
            ),
          ],
        ),
      ),
    );
    if (choice == null) return;
    switch (choice) {
      case 'files':
        await _addFiles();
        break;
      case 'new_folder':
        await _newFolder();
        break;
    }
  }

  Future<void> _newFolder() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('New folder'),
        content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Folder name')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: const Text('Create')),
        ],
      ),
    ).whenComplete(() => Future<void>.delayed(
        const Duration(milliseconds: 200), controller.dispose));
    if (name == null || name.isEmpty) return;
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _dao.upsert(VaultItem(
          parentId: _currentParentId, name: name, isFolder: true));
      await _load();
    } catch (e) {
      messenger.showSnackBar(
          SnackBar(content: Text('Could not create folder: $e')));
    }
  }

  Future<void> _addFiles() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await PickerGuard.run(
          () => FilePicker.platform.pickFiles(allowMultiple: true));
      final files = result?.files ?? const [];
      if (files.isEmpty) return;
      setState(() => _busy = true);
      for (final picked in files) {
        if (picked.path == null) continue;
        final ref = await MediaStore.instance.importFile(
          picked.path!,
          originalName: picked.name,
          deleteSource: false,
        );
        await _dao.upsert(VaultItem(
          parentId: _currentParentId,
          name: picked.name,
          ref: ref,
          mime: _categoryOf(picked.name),
          size: picked.size,
        ));
      }
      await _load();
    } catch (e) {
      messenger.showSnackBar(
          SnackBar(content: Text('Could not add files: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

}
