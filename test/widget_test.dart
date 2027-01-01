import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:campus_vault/core/celebrations/celebration_registry.dart';
import 'package:campus_vault/core/settings/settings_provider.dart';
import 'package:campus_vault/core/vault/vault_manager.dart';
import 'package:campus_vault/core/vault/vault_session.dart';
import 'package:campus_vault/main.dart';

void main() {
  testWidgets('App launches directly to HomeScreen without login, register, or guest',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsProvider(prefs);
    final session = VaultSession();
    final vaultManager = VaultManager(session);
    addTearDown(settings.dispose);

    await tester.pumpWidget(
      AllInOneApp(
        prefs: prefs,
        settings: settings,
        session: session,
        vaultManager: vaultManager,
      ),
    );
    await tester.pump();

    final expectedTitle =
        CelebrationRegistry.activeEvent()?.title ?? 'CampusVault';
    expect(find.text(expectedTitle), findsOneWidget);
    expect(find.text('Login'), findsNothing);
    expect(find.text('Register new space'), findsNothing);
    expect(find.text('Continue as guest'), findsNothing);
  });
}
