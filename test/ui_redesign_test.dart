import 'package:campus_vault/core/settings/settings_provider.dart';
import 'package:campus_vault/core/shortcuts/feature_shortcut_controller.dart';
import 'package:campus_vault/core/theme/app_theme.dart';
import 'package:campus_vault/core/vault/crypto.dart';
import 'package:campus_vault/core/vault/vault_session.dart';
import 'package:campus_vault/features/attendance/attendance_models.dart';
import 'package:campus_vault/features/college/college_info_screen.dart';
import 'package:campus_vault/features/home/home_order_provider.dart';
import 'package:campus_vault/features/home/home_screen.dart';
import 'package:campus_vault/features/home/settings_sheet.dart';
import 'package:campus_vault/features/pdf_tools/pdf_tools_screen.dart';
import 'package:campus_vault/features/registry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _contrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final bright = l1 > l2 ? l1 : l2;
  final dark = l1 > l2 ? l2 : l1;
  return (bright + 0.05) / (dark + 0.05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  for (final brightness in [Brightness.light, Brightness.dark]) {
    final label = brightness == Brightness.light ? 'light' : 'dark';
    ThemeData buildTheme() => brightness == Brightness.light
        ? AppTheme.light()
        : AppTheme.dark();

    testWidgets(
      'HomeScreen renders cleanly in $label mode on 320px width and 1.4x text scale (normal, edit, search, pinned)',
      (tester) async {
        final theme = buildTheme();
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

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
            child: MaterialApp(
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.4),
                ),
                child: child!,
              ),
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('CampusVault'), findsOneWidget);
        expect(find.text('All'), findsOneWidget);
        expect(find.text('Pinned'), findsOneWidget);
        final homeListScrollable = find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first;
        for (final cat in FeatureCategory.values) {
          await tester.scrollUntilVisible(
            find.text(cat.label),
            200,
            scrollable: homeListScrollable,
          );
          expect(find.text(cat.label), findsOneWidget);
        }
        await tester.scrollUntilVisible(
          find.text(FeatureCategory.values.first.label),
          -200,
          scrollable: homeListScrollable,
        );
        expect(tester.takeException(), isNull);

        // System back gesture exits edit mode instead of popping the app.
        await tester.tap(find.byTooltip('Rearrange'));
        await tester.pumpAndSettle();
        expect(find.text('Drag tiles to reorder'), findsOneWidget);
        expect(await tester.binding.handlePopRoute(), isTrue);
        await tester.pumpAndSettle();
        expect(find.text('Drag tiles to reorder'), findsNothing);
        expect(find.byTooltip('Rearrange'), findsOneWidget);

        // Toggle edit mode again (3 action icons per narrow tile) and verify contextual subtitles.
        await tester.tap(find.byTooltip('Rearrange'));
        await tester.pumpAndSettle();
        expect(find.text('Drag tiles to reorder'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.enterText(find.byType(TextField), 'pdf');
        await tester.pumpAndSettle();
        expect(find.text('Clear search to reorder'), findsOneWidget);
        await tester.enterText(find.byType(TextField), '');
        await tester.pumpAndSettle();

        await tester.tap(find.text('Pinned'));
        await tester.pumpAndSettle();
        expect(find.text('Tap pin to unpin tools'), findsOneWidget);
        await tester.tap(find.text('All'));
        await tester.pumpAndSettle();

        // Exit edit mode, filter with search (tool + category), clear search.
        await tester.tap(find.byTooltip('Done'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'pdf');
        await tester.pumpAndSettle();
        expect(find.text('PDF Tools'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.enterText(find.byType(TextField), 'campus');
        await tester.pumpAndSettle();
        expect(find.text('College Info'), findsOneWidget);
        expect(find.text('Attendance Tracker'), findsOneWidget);
        expect(find.text('Study Planner'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.enterText(find.byType(TextField), 'zzzz_no_match');
        await tester.pumpAndSettle();
        expect(find.text('No matching tools'), findsOneWidget);
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();

        // Switch to Pinned tab and open Pin tools sheet.
        await tester.tap(find.text('Pinned'));
        await tester.pumpAndSettle();
        expect(find.text('No pinned tools'), findsOneWidget);
        await tester.tap(find.text('Pin a tool'));
        await tester.pumpAndSettle();
        expect(find.text('Pin tools'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'SettingsSheet, CollegeInfoScreen, and PdfToolsScreen render without overflow in $label mode (320px, 1.4x)',
      (tester) async {
        final theme = buildTheme();
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // CollegeInfoScreen lands directly on NIT Hamirpur options.
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.4),
              ),
              child: child!,
            ),
            home: const CollegeInfoScreen(),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Choose your college'), findsNothing);
        expect(find.text('Result'), findsOneWidget);
        expect(find.text('Syllabus'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // PdfToolsScreen renders cleanly.
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.4),
              ),
              child: child!,
            ),
            home: const PdfToolsScreen(),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Organize Pages'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // SettingsSheet renders both tabs cleanly.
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
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.4),
                ),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    onPressed: () => showSettingsSheet(ctx),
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
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Data'));
        await tester.pumpAndSettle();
        expect(find.text('Export backup'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  test('AppTheme meets WCAG AA contrast for text, primary, and status tokens', () {
    for (final isDark in [false, true]) {
      final theme = isDark ? AppTheme.dark() : AppTheme.light();
      final scheme = theme.colorScheme;
      final bg = scheme.surfaceContainerLowest;
      final surface = scheme.surface;

      expect(_contrastRatio(scheme.onSurface, bg), greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(scheme.onSurface, surface), greaterThanOrEqualTo(4.5));
      expect(
        _contrastRatio(scheme.onSurfaceVariant, surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(_contrastRatio(scheme.primary, surface), greaterThanOrEqualTo(4.5));
      expect(
        _contrastRatio(scheme.onPrimary, scheme.primary),
        greaterThanOrEqualTo(4.5),
      );

      for (final status in AttendanceStatus.values) {
        final c = status.colorFor(isDark);
        expect(_contrastRatio(c, surface), greaterThanOrEqualTo(4.0));
        final onFill = isDark ? const Color(0xFF111110) : Colors.white;
        expect(_contrastRatio(onFill, c), greaterThanOrEqualTo(4.0));
      }

      for (final f in FeatureRegistry.all) {
        // White glyph inside solid rounded-square icon badge.
        expect(_contrastRatio(Colors.white, f.color), greaterThanOrEqualTo(4.5));
      }
      for (final cat in FeatureCategory.values) {
        expect(
          _contrastRatio(cat.accentFor(isDark), surface),
          greaterThanOrEqualTo(4.0),
        );
      }
    }
  });

  test('TabBarTheme suppresses duplicate bottom divider alongside AppBar.shape', () {
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      expect(theme.tabBarTheme.dividerHeight, 0);
      expect(theme.tabBarTheme.dividerColor, Colors.transparent);
      expect(theme.appBarTheme.shape, isA<Border>());
    }
  });

  test('FeatureRegistry has unique icons across active features', () {
    final icons = FeatureRegistry.all.map((f) => f.icon).toList();
    expect(icons.toSet().length, icons.length);
  });
}
