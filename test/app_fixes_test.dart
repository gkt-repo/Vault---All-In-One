import 'package:campus_vault/core/settings/settings_provider.dart';
import 'package:campus_vault/core/vault/crypto.dart';
import 'package:campus_vault/core/vault/lock_settings.dart';
import 'package:campus_vault/core/vault/vault_manager.dart';
import 'package:campus_vault/core/vault/vault_session.dart';
import 'package:campus_vault/features/auth/auth_gate.dart';
import 'package:campus_vault/features/home/home_order_provider.dart';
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

  testWidgets('AuthGate displays CampusVault branding without errors', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsProvider(prefs);
    final session = VaultSession();
    addTearDown(settings.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider<VaultSession>.value(value: session),
          Provider(create: (_) => VaultManager(session)),
        ],
        child: const MaterialApp(home: AuthGate()),
      ),
    );
    await tester.pump();

    expect(find.text('Vault'), findsOneWidget);
    expect(find.text('CAMPUSVAULT'), findsOneWidget);
    expect(find.text('Register new space'), findsOneWidget);
  });

  testWidgets('SettingsSheet displays updated version, 5m auto-lock fallback, 30m option, and App PIN', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsProvider(prefs);
    final session = VaultSession()
      ..onUnlocked(
        slotIndex: 0,
        isGuest: false,
        masterKey: VaultCrypto.randomKey(),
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
          Provider(create: (_) => VaultManager(session)),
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

    expect(find.textContaining('Version 3.0.0'), findsOneWidget);

    await tester.tap(find.text('Security'));
    await tester.pumpAndSettle();

    expect(find.text('Auto-lock timer'), findsOneWidget);
    expect(
      find.text('After ${LockSettings.defaultIdleMinutes} minutes of inactivity'),
      findsOneWidget,
    );
    expect(find.text('App PIN'), findsOneWidget);

    await tester.tap(find.text('Auto-lock timer'));
    await tester.pumpAndSettle();
    expect(find.text('After 30 minutes'), findsOneWidget);
  });
}
