/// Suppresses the lock-on-background reaction for the brief window while a
/// system file/image picker is in front of the app.
///
/// Launching an OS file/photo picker (file_picker, image_picker) backgrounds
/// the app exactly like the user switching away — Android stops the host
/// Activity while the picker's own Activity is in front — so
/// `main.dart`'s lifecycle observer would otherwise lock the space (closing
/// the DB and wiping the media key) before the picker even returns a result,
/// making every picker-based import fail with "MediaStore is not open".
/// Wrap any such picker call in [PickerGuard.run] so the lifecycle observer
/// knows this particular pause isn't the user actually leaving.
class PickerGuard {
  PickerGuard._();

  static int _active = 0;

  /// True while at least one guarded picker call is in flight.
  static bool get isActive => _active > 0;

  static Future<T> run<T>(Future<T> Function() action) async {
    _active++;
    try {
      return await action();
    } finally {
      _active--;
    }
  }
}
