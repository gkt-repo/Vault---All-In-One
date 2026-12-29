import 'package:campus_vault/core/shortcuts/feature_shortcut_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.gulshan.allinone/feature_shortcuts');
  final calls = <MethodCall>[];
  String? initialFeature;
  var cleanupFails = false;
  late FeatureShortcutController controller;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    calls.clear();
    initialFeature = null;
    cleanupFails = false;
    controller = FeatureShortcutController();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'getInitialFeatureIntent') return initialFeature;
          if (cleanupFails) throw PlatformException(code: 'shortcut_cleanup');
          return null;
        });
  });

  tearDown(() {
    controller.dispose();
    channel.setMethodCallHandler(null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test(
    'upgrade cleanup keeps supported shortcuts and retires removed tools',
    () async {
      await controller.initialize();
      final cleanup = calls.singleWhere(
        (call) => call.method == 'disableUnavailableFeatureShortcuts',
      );
      final available = cleanup.arguments['featureIds'] as List;
      expect(
        available,
        containsAll([
          'notes',
          'study',
          'attendance',
          'vault',
          'pdf_tools',
          'text_tools',
          'task_reminder',
          'borrow_lend',
        ]),
      );
      expect(
        available,
        isNot(
          anyElement(
            isIn([
              'planner',
              'discount',
              'emi',
              'fuel',
              'gift',
              'inventory',
              'packing',
              'pantry',
              'shopping',
              'vehicle',
              'pdf_text_editor',
              'pdf_organize',
              'pdf_merge_split',
              'pdf_convert',
              'pdf_compress_secure',
              'warranty',
              'receipt',
              'unit',
              'clipboard',
              'bill',
              'countdown',
              'expense',
              'password',
              'home_renters',
            ]),
          ),
        ),
      );
      await controller.initialize();
      expect(
        calls.where(
          (call) => call.method == 'disableUnavailableFeatureShortcuts',
        ),
        hasLength(1),
      );
    },
  );

  test('an old pinned shortcut cannot open a retired screen', () async {
    for (final retiredId in [
      'planner',
      'bill',
      'pdf_merge_split',
      'clipboard',
      'expense',
      'password',
      'home_renters',
    ]) {
      final retiredController = FeatureShortcutController();
      initialFeature = retiredId;
      await retiredController.initialize();
      expect(retiredController.pendingFeatureId, isNull);
      expect(retiredController.consumePendingFeature(), isNull);
      retiredController.dispose();
    }
  });

  test('supported shortcuts still open their feature once', () async {
    initialFeature = 'notes';
    await controller.initialize();
    expect(controller.consumePendingFeature(), 'notes');
    expect(controller.consumePendingFeature(), isNull);
  });

  test('launcher cleanup failure does not lose a supported launch', () async {
    initialFeature = 'attendance';
    cleanupFails = true;
    await controller.initialize();
    expect(controller.consumePendingFeature(), 'attendance');
  });
}
