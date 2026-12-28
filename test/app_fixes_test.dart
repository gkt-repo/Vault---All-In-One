import 'package:campus_vault/core/settings/settings_provider.dart';
import 'package:campus_vault/core/shortcuts/feature_shortcut_controller.dart';
import 'package:campus_vault/core/vault/crypto.dart';
import 'package:campus_vault/core/vault/vault_session.dart';
import 'package:campus_vault/features/home/home_order_provider.dart';
import 'package:campus_vault/features/home/home_screen.dart';
import 'package:campus_vault/features/home/settings_sheet.dart';
import 'package:campus_vault/features/registry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('FeatureRegistry random_picker matches implemented tabs', () {
    final picker = FeatureRegistry.byId['random_picker'];
    expect(picker, isNotNull);
    expect(picker!.subtitle, 'Names, dice, coin & number');
    expect(picker.keywords, isNot(contains('wheel')));
  });

  testWidgets('HomeScreen opens directly with no login, register, or guest UI', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsProvider(prefs);
    final session = VaultSession();
    final shortcuts = FeatureShortcutController();
    addTearDown(() {
      shortcuts.dispose();
      settings.dispose();
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider<VaultSession>.value(value: session),
          ChangeNotifierProvider<FeatureShortcutController>.value(
            value: shortcuts,
          ),
          ChangeNotifierProvider(create: (_) => HomeOrderProvider(session)),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pump();

    expect(find.text('CampusVault'), findsOneWidget);
    expect(find.text('Login'), findsNothing);
    expect(find.text('Register new space'), findsNothing);
    expect(find.text('Continue as guest'), findsNothing);
  });

  testWidgets('SettingsSheet displays General and Data tabs without Security controls', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsProvider(prefs);
    final session = VaultSession()
      ..onUnlocked(
        slotIndex: -1,
        isGuest: false,
        masterKey: VaultCrypto.randomKey(),
        autoUnlockEnabled: true,
      );
    addTearDown(() async {
      await session.lock();
      settings.dispose();
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider<VaultSession>.value(value: session),
          ChangeNotifierProvider(create: (_) => HomeOrderProvider(session)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showSettingsSheet(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('General'), findsOneWidget);
    expect(find.text('Data'), findsOneWidget);
    expect(find.text('Security'), findsNothing);
    expect(find.textContaining('Version 4.0.0'), findsOneWidget);
    expect(find.text('Auto-lock timer'), findsNothing);
    expect(find.text('App PIN'), findsNothing);
    expect(find.text('Startup authentication'), findsNothing);
    expect(find.text('Lock space'), findsNothing);

    await tester.tap(find.text('Data'));
    await tester.pumpAndSettle();

    expect(find.text('Export backup'), findsOneWidget);
    expect(find.text('Import backup'), findsOneWidget);
    expect(find.text('CLOUD BACKUP (GOOGLE DRIVE)'), findsOneWidget);
    expect(find.text('Backup unavailable in guest mode'), findsNothing);
  });

  test('VaultSession skips background lock only for auto-unlock real spaces', () async {
    final session = VaultSession();
    expect(session.autoUnlockEnabled, isFalse);
    expect(session.shouldLockOnBackground, isTrue);

    // Real space requiring authentication still locks on background.
    session.onUnlocked(
      slotIndex: 0,
      isGuest: false,
      masterKey: VaultCrypto.randomKey(),
    );
    expect(session.autoUnlockEnabled, isFalse);
    expect(session.shouldLockOnBackground, isTrue);

    // Enabling auto-unlock keeps the session open across backgrounding without
    // triggering extra session listeners (such as backup runs).
    var notifications = 0;
    session.addListener(() => notifications++);
    session.setAutoUnlockEnabled(true);
    expect(session.autoUnlockEnabled, isTrue);
    expect(session.shouldLockOnBackground, isFalse);
    expect(notifications, 0);

    // Disabling auto-unlock immediately restores background locking.
    session.setAutoUnlockEnabled(false);
    expect(session.autoUnlockEnabled, isFalse);
    expect(session.shouldLockOnBackground, isTrue);
    expect(notifications, 0);

    // Unlocking directly with auto-unlock sets the flag synchronously.
    session.onUnlocked(
      slotIndex: -1,
      isGuest: false,
      masterKey: VaultCrypto.randomKey(),
      autoUnlockEnabled: true,
    );
    expect(session.autoUnlockEnabled, isTrue);
    expect(session.shouldLockOnBackground, isFalse);

    // Locking clears the flag.
    await session.lock();
    expect(session.autoUnlockEnabled, isFalse);
    expect(session.shouldLockOnBackground, isTrue);

    // Guest sessions always lock/wipe on background even if true is passed.
    session.onUnlocked(
      isGuest: true,
      masterKey: VaultCrypto.randomKey(),
      autoUnlockEnabled: true,
    );
    expect(session.autoUnlockEnabled, isFalse);
    expect(session.shouldLockOnBackground, isTrue);
    session.setAutoUnlockEnabled(true);
    expect(session.autoUnlockEnabled, isFalse);
    expect(session.shouldLockOnBackground, isTrue);

    await session.lock();
  });
}
