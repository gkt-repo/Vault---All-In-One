import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:campus_vault/core/settings/settings_provider.dart';
import 'package:campus_vault/main.dart';

void main() {
  testWidgets('Launch gate shows the login / register / skip chooser',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsProvider(prefs);

    await tester.pumpWidget(AllInOneApp(prefs: prefs, settings: settings));
    await tester.pump();

    // With no space unlocked, the AuthGate shows the launch chooser rather
    // than the home tiles.
    expect(find.text('Vault'), findsOneWidget);
    expect(find.text('Login'), findsOneWidget);
    expect(find.text('Register new space'), findsOneWidget);
  });
}
