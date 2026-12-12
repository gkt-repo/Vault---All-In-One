import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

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
          title: const Text('Compress & Secure'),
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
  final VoidCallback onPick;
  const _PdfHeader({required this.pdf, required this.onPick});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: const Icon(Icons.picture_as_pdf_rounded),
        title: Text(pdf == null ? 'No PDF selected' : p.basename(pdf!.path)),
        trailing: TextButton(
          onPressed: onPick,
          child: Text(pdf == null ? 'Pick' : 'Change'),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- compress

class _CompressTab extends StatefulWidget {
  const _CompressTab();
  @override
  State<_CompressTab> createState() => _CompressTabState();
}

class _CompressTabState extends State<_CompressTab> {
  File? _pdf;
  double _quality = 60;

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
      () => PdfService.instance.compress(pdf, imageQuality: _quality.round()),
      message: 'Compressing…',
    );
    if (out != null && mounted) {
      await showPdfResult(context, files: [out], title: 'PDF compressed');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PdfHeader(pdf: _pdf, onPick: _pick),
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
            'Lower quality = smaller file. Only image-heavy PDFs shrink much.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const Spacer(),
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

class _ProtectTabState extends State<_ProtectTab> {
  File? _pdf;
  final _pwd = TextEditingController();
  bool _obscure = true;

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
    if (_pwd.text.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Enter a password')));
      return;
    }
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
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PdfHeader(pdf: _pdf, onPick: _pick),
          const SizedBox(height: 20),
          TextField(
            controller: _pwd,
            obscureText: _obscure,
            decoration: InputDecoration(
              labelText: 'Password',
              helperText: 'Required to open the protected file (AES-256)',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
          const Spacer(),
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

class _UnlockTabState extends State<_UnlockTab> {
  File? _pdf;
  final _pwd = TextEditingController();
  bool _obscure = true;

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
    if (_pwd.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter the current password')),
      );
      return;
    }
    final out = await runPdfTask(
      context,
      () => PdfService.instance.decrypt(pdf, _pwd.text),
      message: 'Unlocking…',
    );
    if (out != null && mounted) {
      await showPdfResult(context, files: [out], title: 'Password removed');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PdfHeader(pdf: _pdf, onPick: _pick),
          const SizedBox(height: 20),
          TextField(
            controller: _pwd,
            obscureText: _obscure,
            decoration: InputDecoration(
              labelText: 'Current password',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
          const Spacer(),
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
