import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../vault/media_store.dart';

/// Push a full-screen, zoomable viewer for one or more encrypted image
/// references. Bytes are decrypted in memory by [MediaStore] and shown with
/// `Image.memory`, so a plaintext copy never touches disk. Screenshots are
/// already blocked app-wide by FLAG_SECURE.
Future<void> showEncryptedImageViewer(
  BuildContext context,
  List<String> refs, {
  int initialIndex = 0,
}) {
  if (refs.isEmpty) return Future.value();
  return Navigator.of(context).push(
    PageRouteBuilder(
      opaque: false,
      barrierColor: Colors.black,
      pageBuilder: (context, animation, secondaryAnimation) =>
          _ImageViewer(refs: refs, initialIndex: initialIndex),
    ),
  );
}

class _ImageViewer extends StatefulWidget {
  const _ImageViewer({required this.refs, required this.initialIndex});
  final List<String> refs;
  final int initialIndex;

  @override
  State<_ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<_ImageViewer> {
  late final PageController _controller =
      PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final multiple = widget.refs.length > 1;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        title: multiple ? Text('${_index + 1} / ${widget.refs.length}') : null,
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: widget.refs.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (_, i) => InteractiveViewer(
          minScale: 1,
          maxScale: 5,
          child: Center(child: _Decrypted(ref: widget.refs[i])),
        ),
      ),
    );
  }
}

class _Decrypted extends StatefulWidget {
  const _Decrypted({required this.ref});
  final String ref;

  @override
  State<_Decrypted> createState() => _DecryptedState();
}

class _DecryptedState extends State<_Decrypted> {
  Uint8List? _bytes;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final bytes = await MediaStore.instance.bytesFor(widget.ref);
    if (!mounted) return;
    setState(() {
      _bytes = bytes;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const CircularProgressIndicator(color: Colors.white);
    }
    final bytes = _bytes;
    if (bytes == null) {
      return const Icon(Icons.broken_image_outlined,
          color: Colors.white54, size: 64);
    }
    return Image.memory(bytes, fit: BoxFit.contain);
  }
}
