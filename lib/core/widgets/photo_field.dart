import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../vault/media_store.dart';
import '../vault/picker_guard.dart';
import 'encrypted_image.dart';
import 'media_viewer.dart';

/// The action chosen from the photo picker sheet. Distinguishes an explicit
/// "Remove photo" from dismissing the sheet (which returns null), so cancelling
/// never wipes an existing photo.
enum _PhotoAction { view, camera, gallery, remove }

/// A tappable box that lets the user pick a photo (camera or gallery) and shows
/// the current image. The picked image is encrypted into the active space's
/// media directory via [MediaStore]; [onChanged] receives the opaque media
/// reference (not a plaintext path). Used by inventory, warranty and receipt.
class PhotoField extends StatelessWidget {
  final String? path;
  final ValueChanged<String?> onChanged;
  final double height;

  const PhotoField({
    super.key,
    required this.path,
    required this.onChanged,
    this.height = 160,
  });

  Future<void> _pick(BuildContext context) async {
    final action = await showModalBottomSheet<_PhotoAction>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (path != null)
              ListTile(
                leading: const Icon(Icons.fullscreen),
                title: const Text('View full screen'),
                onTap: () => Navigator.pop(context, _PhotoAction.view),
              ),
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('Take photo'),
              onTap: () => Navigator.pop(context, _PhotoAction.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(context, _PhotoAction.gallery),
            ),
            if (path != null)
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Remove photo'),
                onTap: () => Navigator.pop(context, _PhotoAction.remove),
              ),
          ],
        ),
      ),
    );
    // A null action means the sheet was dismissed (tap-outside / back) — do
    // nothing so an existing photo is preserved.
    if (action == null) return;
    if (action == _PhotoAction.view) {
      if (path != null && context.mounted) {
        await showEncryptedImageViewer(context, [path!]);
      }
      return;
    }
    if (action == _PhotoAction.remove) {
      onChanged(null);
      return;
    }
    final source =
        action == _PhotoAction.camera ? ImageSource.camera : ImageSource.gallery;
    try {
      final picked = await PickerGuard.run(
          () => ImagePicker().pickImage(source: source, imageQuality: 70));
      if (picked == null) return;
      // Encrypt into the space's media dir; the plaintext temp file the picker
      // handed us is deleted inside importFile.
      final ref = await MediaStore.instance.importFile(picked.path);
      onChanged(ref);
    } catch (_) {
      // Camera/gallery/encryption unavailable — ignore silently.
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasImage = path != null;
    return GestureDetector(
      onTap: () => _pick(context),
      child: Container(
        height: height,
        width: double.infinity,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Theme.of(context)
              .colorScheme
              .surfaceContainerHighest
              .withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(12),
        ),
        child: hasImage
            ? EncryptedImage(mediaRef: path, fit: BoxFit.cover)
            : const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add_a_photo_outlined, size: 32),
                  SizedBox(height: 6),
                  Text('Add photo'),
                ],
              ),
      ),
    );
  }
}
