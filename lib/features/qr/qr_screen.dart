import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/db/dao.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/vault/picker_guard.dart';

class QrItem {
  final String id;
  String data;
  String kind; // 'scanned' | 'generated'
  int createdAt;
  QrItem({String? id, required this.data, required this.kind, int? createdAt})
      : id = id ?? newId(),
        createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;
  Map<String, Object?> toMap() =>
      {'id': id, 'data': data, 'kind': kind, 'createdAt': createdAt};
  factory QrItem.fromMap(Map<String, Object?> m) => QrItem(
        id: m['id'] as String,
        data: m['data'] as String,
        kind: m['kind'] as String,
        createdAt: m['createdAt'] as int,
      );
}

final _qrDao =
    Dao<QrItem>('qr_history', toMap: (q) => q.toMap(), fromMap: QrItem.fromMap);

// Bumped whenever a QR code is scanned or generated so the History tab can
// refresh without the user leaving and re-entering the screen.
final ValueNotifier<int> _qrRevision = ValueNotifier<int>(0);

Future<void> _saveQr(QrItem item) async {
  await _qrDao.upsert(item);
  _qrRevision.value++;
}

// Escape the characters that are structural in WIFI:/MECARD: payloads so an
// SSID/password/name containing ; : , \ or " produces a valid string.
String _escapeQr(String value) =>
    value.replaceAllMapped(RegExp(r'[\\;:,"]'), (m) => '\\${m[0]}');

class QrScreen extends StatelessWidget {
  const QrScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('QR Tools'),
          bottom: const TabBar(tabs: [
            Tab(text: 'Scan', icon: Icon(Icons.qr_code_scanner)),
            Tab(text: 'Generate', icon: Icon(Icons.qr_code_2)),
            Tab(text: 'History', icon: Icon(Icons.history)),
          ]),
        ),
        body: const TabBarView(
          children: [_ScanTab(), _GenerateTab(), _HistoryTab()],
        ),
      ),
    );
  }
}

class _ScanTab extends StatefulWidget {
  const _ScanTab();
  @override
  State<_ScanTab> createState() => _ScanTabState();
}

class _ScanTabState extends State<_ScanTab> with WidgetsBindingObserver {
  final MobileScannerController _controller = MobileScannerController();
  String? _result;
  bool _handled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_controller.start());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The camera must be released when the app is backgrounded and
    // restarted when it returns, otherwise it fails with genericError.
    //
    // Bail out until the controller is initialized: the OS camera-permission
    // dialog briefly pushes the app into inactive/paused *before* startup
    // finishes, and stopping an uninitialized controller aborts that startup
    // and surfaces as genericError.
    if (!_controller.value.isInitialized) return;
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(_controller.start());
        break;
      case AppLifecycleState.inactive:
        unawaited(_controller.stop());
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: MobileScanner(
            controller: _controller,
            onDetect: (capture) async {
              if (_handled) return;
              final code = capture.barcodes.firstOrNull?.rawValue;
              if (code == null || code.isEmpty) return;
              _handled = true;
              if (mounted) setState(() => _result = code);
              await _saveQr(QrItem(data: code, kind: 'scanned'));
              await Future.delayed(const Duration(seconds: 2));
              if (mounted) _handled = false;
            },
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.no_photography, size: 48),
                    const SizedBox(height: 12),
                    Text(
                      'Camera unavailable (${error.errorCode.name}).\n\n'
                      'Grant camera permission to scan QR codes, '
                      'then tap Retry.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () async {
                        await _controller.stop();
                        await _controller.start();
                      },
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_result != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Card(
              child: ListTile(
                title: SelectableText(_result!),
                trailing: IconButton(
                  icon: const Icon(Icons.copy),
                  onPressed: () => Clipboard.setData(
                      ClipboardData(text: _result!)),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _GenerateTab extends StatefulWidget {
  const _GenerateTab();
  @override
  State<_GenerateTab> createState() => _GenerateTabState();
}

class _GenerateTabState extends State<_GenerateTab> {
  String _mode = 'text';
  final _text = TextEditingController();
  final _ssid = TextEditingController();
  final _pass = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  String _data = '';
  XFile? _logo;

  @override
  void dispose() {
    _text.dispose();
    _ssid.dispose();
    _pass.dispose();
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _build() {
    switch (_mode) {
      case 'wifi':
        final ssid = _ssid.text.trim();
        _data = ssid.isEmpty
            ? ''
            : 'WIFI:T:WPA;S:${_escapeQr(ssid)};P:${_escapeQr(_pass.text)};;';
        break;
      case 'contact':
        final name = _name.text.trim();
        final phone = _phone.text.trim();
        _data = (name.isEmpty && phone.isEmpty)
            ? ''
            : 'MECARD:N:${_escapeQr(name)};TEL:${_escapeQr(phone)};;';
        break;
      default:
        _data = _text.text.trim();
    }
    setState(() {});
  }

  Future<void> _pickLogo() async {
    final image = await PickerGuard.run(
      () => ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
      ),
    );
    if (!mounted || image == null) return;
    setState(() => _logo = image);
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'text', label: Text('Text/URL')),
            ButtonSegment(value: 'wifi', label: Text('Wi-Fi')),
            ButtonSegment(value: 'contact', label: Text('Contact')),
          ],
          selected: {_mode},
          onSelectionChanged: (s) => setState(() {
            _mode = s.first;
            _data = '';
          }),
        ),
        const SizedBox(height: 16),
        if (_mode == 'text')
          TextField(
            controller: _text,
            decoration: const InputDecoration(labelText: 'Text or URL'),
          ),
        if (_mode == 'wifi') ...[
          TextField(
              controller: _ssid,
              decoration: const InputDecoration(labelText: 'Network name (SSID)')),
          const SizedBox(height: 8),
          TextField(
              controller: _pass,
              decoration: const InputDecoration(labelText: 'Password')),
        ],
        if (_mode == 'contact') ...[
          TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name')),
          const SizedBox(height: 8),
          TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Phone')),
        ],
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: _pickLogo,
          icon: const Icon(Icons.image_outlined),
          label: Text(_logo == null ? 'Add image/logo' : 'Change image/logo'),
        ),
        if (_logo != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  File(_logo!.path),
                  width: 48,
                  height: 48,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 12),
              TextButton.icon(
                onPressed: () => setState(() => _logo = null),
                icon: const Icon(Icons.close),
                label: const Text('Remove image'),
              ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () async {
            _build();
            if (_data.isNotEmpty) {
              await _saveQr(QrItem(data: _data, kind: 'generated'));
            }
          },
          icon: const Icon(Icons.qr_code_2),
          label: const Text('Generate'),
        ),
        const SizedBox(height: 24),
        if (_data.isNotEmpty)
          Center(
            child: Container(
              padding: const EdgeInsets.all(16),
              color: Colors.white,
              child: QrImageView(
                data: _data,
                size: 220,
                errorCorrectionLevel: QrErrorCorrectLevel.H,
                embeddedImage: _logo == null ? null : FileImage(File(_logo!.path)),
                embeddedImageStyle: const QrEmbeddedImageStyle(
                  size: Size(48, 48),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _HistoryTab extends StatefulWidget {
  const _HistoryTab();
  @override
  State<_HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends State<_HistoryTab> {
  List<QrItem> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
    _qrRevision.addListener(_load);
  }

  @override
  void dispose() {
    _qrRevision.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final items = await _qrDao.all(orderBy: 'createdAt DESC');
    if (!mounted) return;
    setState(() => _items = items);
  }

  Future<void> _confirmDelete(QrItem q) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete entry?'),
        content: Text('Delete "${q.data}" from history? '
            'This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await _qrDao.delete(q.id);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) {
      return const Center(child: Text('No scans or codes yet'));
    }
    return ListView(
      children: _items
          .map((q) => ListTile(
                leading: Icon(q.kind == 'scanned'
                    ? Icons.qr_code_scanner
                    : Icons.qr_code_2),
                title: Text(q.data, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                    '${q.kind} • ${Fmt.dateTime(DateTime.fromMillisecondsSinceEpoch(q.createdAt))}'),
                trailing: IconButton(
                  icon: const Icon(Icons.copy),
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: q.data)),
                ),
                onLongPress: () => _confirmDelete(q),
              ))
          .toList(),
    );
  }
}
