import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../vault/media_store.dart';

/// Renders an image stored as an encrypted media reference by decrypting it in
/// memory (via [MediaStore]) and showing it with `Image.memory` — the plaintext
/// bytes never hit disk. While decrypting, and if the blob is missing/undecodable,
/// it shows [placeholder].
class EncryptedImage extends StatefulWidget {
  final String? mediaRef;
  final BoxFit fit;
  final Widget placeholder;

  const EncryptedImage({
    super.key,
    required this.mediaRef,
    this.fit = BoxFit.cover,
    this.placeholder = const SizedBox.shrink(),
  });

  @override
  State<EncryptedImage> createState() => _EncryptedImageState();
}

class _EncryptedImageState extends State<EncryptedImage> {
  Uint8List? _bytes;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(EncryptedImage old) {
    super.didUpdateWidget(old);
    if (old.mediaRef != widget.mediaRef) _load();
  }

  Future<void> _load() async {
    final ref = widget.mediaRef;
    if (ref == null) {
      setState(() {
        _bytes = null;
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    final bytes = await MediaStore.instance.bytesFor(ref);
    if (!mounted) return;
    setState(() {
      _bytes = bytes;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (bytes == null) return widget.placeholder;
    return Image.memory(
      bytes,
      fit: widget.fit,
      gaplessPlayback: true,
      errorBuilder: (context, error, stack) => widget.placeholder,
    );
  }
}
