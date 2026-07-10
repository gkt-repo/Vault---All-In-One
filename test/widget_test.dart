import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:all_in_one/main.dart';

void main() {
  testWidgets('Launch gate shows the login / register / skip chooser',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(AllInOneApp(prefs: prefs));
    await tester.pump();

    // With no space unlocked, the AuthGate shows the launch chooser rather
    // than the home tiles.
    expect(find.text('All In One'), findsOneWidget);
    expect(find.text('Login'), findsOneWidget);
    expect(find.text('Register new space'), findsOneWidget);
  });
}
