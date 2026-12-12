import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../features/registry.dart';

class FeatureShortcutController extends ChangeNotifier {
  static const MethodChannel _channel = MethodChannel(
    'com.gulshan.allinone/feature_shortcuts',
  );

  String? _pendingFeatureId;
  bool _initialized = false;

  String? get pendingFeatureId => _pendingFeatureId;

  Future<void> initialize() async {
    if (_initialized ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    _initialized = true;
    _channel.setMethodCallHandler(_handleMethodCall);
    try {
      final featureId = await _channel.invokeMethod<String>(
        'getInitialFeatureIntent',
      );
      _setPendingFeature(featureId);
    } on MissingPluginException {
      // Non-Android/test environments do not expose the native shortcut bridge.
    } on PlatformException {
      // Shortcut launch should never block normal app startup.
    }
    try {
      await _channel.invokeMethod<void>('disableUnavailableFeatureShortcuts', {
        'featureIds': FeatureRegistry.byId.keys.toList(),
      });
    } on MissingPluginException {
      // Older native bridges may not support shortcut cleanup yet.
    } on PlatformException {
      // Launcher cleanup should never block normal app startup.
    }
  }

  Future<bool> createPinnedShortcut(FeatureMeta feature) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      final created = await _channel.invokeMethod<bool>(
        'createPinnedFeatureShortcut',
        {
          'featureId': feature.id,
          'label': feature.title,
          // Send the same Material icon and accent colour used by the home
          // tile so the pinned shortcut is recognisable at a glance.
          'iconCodePoint': feature.icon.codePoint,
          // Method channels use signed 32-bit Android colour integers.
          'iconColor': feature.color.toARGB32().toSigned(32),
        },
      );
      return created == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  String? consumePendingFeature() {
    final featureId = _pendingFeatureId;
    _pendingFeatureId = null;
    if (featureId != null) notifyListeners();
    return featureId;
  }

  Future<void> _handleMethodCall(MethodCall call) async {
    if (call.method != 'featureIntent') return;
    _setPendingFeature(call.arguments as String?);
  }

  void _setPendingFeature(String? featureId) {
    if (featureId == null || !FeatureRegistry.byId.containsKey(featureId)) {
      return;
    }
    _pendingFeatureId = featureId;
    notifyListeners();
  }
}
