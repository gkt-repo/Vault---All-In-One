import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../pdf_service.dart';
import '../widgets/pdf_busy.dart';
import '../widgets/pdf_result.dart';

/// Three tabs: compress, protect (encrypt), unlock (decrypt).
class CompressSecureScreen extends StatelessWidget {
  const CompressSecureScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Compress & Secure and Unlock'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Compress'),
              Tab(text: 'Protect'),
              Tab(text: 'Unlock'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [_CompressTab(), _ProtectTab(), _UnlockTab()],
        ),
      ),
    );
  }
}

/// Shared "pick a PDF" header card.
class _PdfHeader extends StatelessWidget {
  final File? pdf;
  final String? subtitle;
  final VoidCallback onPick;
  const _PdfHeader({required this.pdf, this.subtitle, required this.onPick});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: const Icon(Icons.picture_as_pdf_rounded),
        title: Text(
          pdf == null ? 'No PDF selected' : p.basename(pdf!.path),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: subtitle == null ? null : Text(subtitle!),
        trailing: TextButton(
          onPressed: onPick,
          child: Text(pdf == null ? 'Pick' : 'Change'),
        ),
      ),
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

// ---------------------------------------------------------------- compress

class _CompressTab extends StatefulWidget {
  const _CompressTab();
  @override
  State<_CompressTab> createState() => _CompressTabState();
}

class _CompressTabState extends State<_CompressTab>
    with AutomaticKeepAliveClientMixin {
  File? _pdf;
  int? _pdfSize;
  double _quality = 60;

  @override
  bool get wantKeepAlive => true;

  Future<void> _pick() async {
    final file = await runPdfTask(
      context,
      PdfService.instance.pickPdf,
      message: 'Selecting PDF…',
    );
    if (file == null || !mounted) return;
    int? size;
    try {
      size = await file.length();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _pdf = file;
      _pdfSize = size;
    });
  }

  Future<void> _run() async {
    final pdf = _pdf;
    if (pdf == null) return;
    final res = await runPdfTask(
      context,
      () async {
        final before = await pdf.length();
        final out = await PdfService.instance.compress(
          pdf,
          imageQuality: _quality.round(),
        );
        final after = await out.length();
        return (file: out, before: before, after: after);
      },
      message: 'Compressing…',
    );
    if (res != null && mounted) {
      final saved = res.before - res.after;
      final String title;
      if (saved > 0) {
        final pct = saved * 100 / res.before;
        final pctLabel = pct < 1 ? '<1%' : '${pct.toStringAsFixed(0)}%';
        title =
            'Compressed (${_formatBytes(res.before)} → ${_formatBytes(res.after)}, -$pctLabel)';
      } else {
        title =
            'Already optimal (${_formatBytes(res.after)}, could not shrink)';
      }
      await showPdfResult(context, files: [res.file], title: title);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _PdfHeader(
                    pdf: _pdf,
                    subtitle: _pdfSize == null ? null : _formatBytes(_pdfSize!),
                    onPick: _pick,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Image quality: ${_quality.round()}%',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Slider(
                    value: _quality,
                    min: 20,
                    max: 95,
                    divisions: 15,
                    label: '${_quality.round()}%',
                    onChanged: (v) => setState(() => _quality = v),
                  ),
                  Text(
                    'Lower quality = smaller file. Recompresses embedded images (including JPEGs) while keeping text and fonts intact. Text-only or already-tiny PDFs may not shrink further.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _pdf != null ? _run : null,
            icon: const Icon(Icons.compress_rounded),
            label: const Text('Compress'),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- protect

class _ProtectTab extends StatefulWidget {
  const _ProtectTab();
  @override
  State<_ProtectTab> createState() => _ProtectTabState();
}

class _ProtectTabState extends State<_ProtectTab>
    with AutomaticKeepAliveClientMixin {
  File? _pdf;
  final _pwd = TextEditingController();
  final _confirmPwd = TextEditingController();
  bool _obscure = true;
  String? _pwdError;
  String? _confirmError;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _pwd.dispose();
    _confirmPwd.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final file = await runPdfTask(
      context,
      PdfService.instance.pickPdf,
      message: 'Selecting PDF…',
    );
    if (file != null && mounted) setState(() => _pdf = file);
  }

  Future<void> _run() async {
    final pdf = _pdf;
    if (pdf == null) return;
    if (_pwd.text.isEmpty) {
      setState(() {
        _pwdError = 'Enter a password';
        _confirmError = null;
      });
      return;
    }
    if (_pwd.text != _confirmPwd.text) {
      setState(() {
        _pwdError = null;
        _confirmError = 'Passwords do not match';
      });
      return;
    }
    setState(() {
      _pwdError = null;
      _confirmError = null;
    });
    final out = await runPdfTask(
      context,
      () => PdfService.instance.encrypt(pdf, _pwd.text),
      message: 'Protecting…',
    );
    if (out != null && mounted) {
      await showPdfResult(context, files: [out], title: 'PDF protected');
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _PdfHeader(pdf: _pdf, onPick: _pick),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _pwd,
                    obscureText: _obscure,
                    textInputAction: TextInputAction.next,
                    onChanged: (_) {
                      if (_pwdError != null || _confirmError != null) {
                        setState(() {
                          _pwdError = null;
                          _confirmError = null;
                        });
                      }
                    },
                    decoration: InputDecoration(
                      labelText: 'Password',
                      helperText: 'Required to open the protected file (AES-256)',
                      errorText: _pwdError,
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscure ? Icons.visibility : Icons.visibility_off,
                        ),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _confirmPwd,
                    obscureText: _obscure,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) {
                      if (_confirmError != null) {
                        setState(() => _confirmError = null);
                      }
                    },
                    onSubmitted: (_) {
                      if (_pdf != null) _run();
                    },
                    decoration: InputDecoration(
                      labelText: 'Confirm password',
                      errorText: _confirmError,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _pdf != null ? _run : null,
            icon: const Icon(Icons.lock_rounded),
            label: const Text('Protect'),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- unlock

class _UnlockTab extends StatefulWidget {
  const _UnlockTab();
  @override
  State<_UnlockTab> createState() => _UnlockTabState();
}

class _UnlockTabState extends State<_UnlockTab>
    with AutomaticKeepAliveClientMixin {
  File? _pdf;
  final _pwd = TextEditingController();
  bool _obscure = true;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _pwd.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final file = await runPdfTask(
      context,
      PdfService.instance.pickPdf,
      message: 'Selecting PDF…',
    );
    if (file != null && mounted) setState(() => _pdf = file);
  }

  Future<void> _run() async {
    final pdf = _pdf;
    if (pdf == null) return;
    final out = await runPdfTask(
      context,
      () async {
        try {
          return await PdfService.instance.decrypt(pdf, _pwd.text);
        } on PdfPasswordRequired {
          throw const PdfEngineError('Enter the password to unlock this PDF.');
        }
      },
      message: 'Unlocking…',
    );
    if (out != null && mounted) {
      await showPdfResult(context, files: [out], title: 'Password removed');
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _PdfHeader(pdf: _pdf, onPick: _pick),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _pwd,
                    obscureText: _obscure,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) {
                      if (_pdf != null) _run();
                    },
                    decoration: InputDecoration(
                      labelText: 'Current password',
                      helperText: 'Leave blank for permission-locked PDFs',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscure ? Icons.visibility : Icons.visibility_off,
                        ),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _pdf != null ? _run : null,
            icon: const Icon(Icons.lock_open_rounded),
            label: const Text('Remove password'),
          ),
        ],
      ),
    );
  }
}
