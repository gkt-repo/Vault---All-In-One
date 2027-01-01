import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:campus_vault/core/celebrations/celebration_event.dart';
import 'package:campus_vault/core/celebrations/celebration_overlay.dart';
import 'package:campus_vault/core/celebrations/celebration_registry.dart';
import 'package:campus_vault/core/settings/settings_provider.dart';
import 'package:campus_vault/core/shortcuts/feature_shortcut_controller.dart';
import 'package:campus_vault/core/vault/vault_session.dart';
import 'package:campus_vault/features/home/home_order_provider.dart';
import 'package:campus_vault/features/home/home_screen.dart';
import 'package:provider/provider.dart';

void main() {
  group('CelebrationRegistry', () {
    test('uses IST (UTC+5:30) boundary independent of device timezone', () {
      final beforeMidnightIst = DateTime.utc(2026, 12, 31, 18, 29, 59);
      final atMidnightIst = DateTime.utc(2026, 12, 31, 18, 30, 0);

      expect(CelebrationRegistry.activeEvent(beforeMidnightIst), isNull);

      final newYear = CelebrationRegistry.activeEvent(atMidnightIst);
      expect(newYear, isNotNull);
      expect(newYear!.id, 'new_year');
      expect(newYear.title, 'Happy New Year 2027!');
      expect(newYear.style, CelebrationStyle.fireworks);
    });

    test('resolves all fixed annual Indian dates', () {
      final expected = <({int month, int day, String id, CelebrationStyle style})>[
        (month: 1, day: 1, id: 'new_year', style: CelebrationStyle.fireworks),
        (
          month: 1,
          day: 26,
          id: 'republic_day',
          style: CelebrationStyle.tricolorRibbons,
        ),
        (
          month: 8,
          day: 15,
          id: 'independence_day',
          style: CelebrationStyle.tricolorRibbons,
        ),
        (
          month: 9,
          day: 5,
          id: 'teachers_day',
          style: CelebrationStyle.sparkles,
        ),
        (
          month: 9,
          day: 15,
          id: 'engineers_day',
          style: CelebrationStyle.confetti,
        ),
        (
          month: 10,
          day: 2,
          id: 'gandhi_jayanti',
          style: CelebrationStyle.tricolorRibbons,
        ),
        (
          month: 11,
          day: 14,
          id: 'childrens_day',
          style: CelebrationStyle.confetti,
        ),
        (
          month: 12,
          day: 25,
          id: 'christmas',
          style: CelebrationStyle.sparkles,
        ),
      ];

      for (final item in expected) {
        final ist = DateTime.utc(2027, item.month, item.day, 6);
        final instant = ist.subtract(CelebrationRegistry.istOffset);
        final event = CelebrationRegistry.activeEvent(instant);
        expect(event, isNotNull, reason: 'Missing ${item.id}');
        expect(event!.id, item.id);
        expect(event.style, item.style);
      }
    });

    test('includes all 8 variable festivals for every year 2027–2035', () {
      const requiredIds = {
        'makar_sankranti',
        'holi',
        'raksha_bandhan',
        'janmashtami',
        'ganesh_chaturthi',
        'navratri',
        'dussehra',
        'diwali',
      };

      for (var year = 2027; year <= 2035; year++) {
        final found = <String>{};
        var cursor = DateTime.utc(year, 1, 1);
        while (cursor.year == year) {
          for (final event in CelebrationRegistry.eventsForIstDate(
            cursor.year,
            cursor.month,
            cursor.day,
          )) {
            found.add(event.id);
          }
          cursor = cursor.add(const Duration(days: 1));
        }
        expect(
          found.containsAll(requiredIds),
          isTrue,
          reason: 'Missing festivals in $year: ${requiredIds.difference(found)}',
        );
      }
    });

    test('resolves overlapping dates deterministically by priority', () {
      final sep5_2035 = CelebrationRegistry.eventsForIstDate(2035, 9, 5);
      expect(sep5_2035.map((e) => e.id).toList(), [
        'ganesh_chaturthi',
        'teachers_day',
      ]);

      final oct2_2035 = CelebrationRegistry.eventsForIstDate(2035, 10, 2);
      expect(oct2_2035.map((e) => e.id).toList(), [
        'gandhi_jayanti',
        'navratri',
      ]);
    });

    test('computes delay until just past next IST midnight', () {
      final instant = DateTime.utc(2026, 12, 31, 18, 29, 0); // 23:59:00 IST
      final delay = CelebrationRegistry.durationUntilNextIstMidnight(instant);
      expect(delay, const Duration(minutes: 1, milliseconds: 500));
    });
  });

  group('CelebrationOverlay', () {
    Widget buildHomeHarness({
      required bool enabled,
      required DateTime Function() nowProvider,
      required SettingsProvider settings,
      required VaultSession session,
      required FeatureShortcutController shortcuts,
    }) {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider<VaultSession>.value(value: session),
          ChangeNotifierProvider<FeatureShortcutController>.value(
            value: shortcuts,
          ),
          ChangeNotifierProvider(create: (_) => HomeOrderProvider(session)),
        ],
        child: MaterialApp(
          builder: (context, child) => CelebrationOverlay(
            enabled: enabled,
            nowProvider: nowProvider,
            child: child ?? const SizedBox.shrink(),
          ),
          home: const HomeScreen(),
        ),
      );
    }

    testWidgets(
      'shows event name in HomeScreen header, stays non-blocking, and dismisses particles after 5s',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final settings = SettingsProvider(prefs);
        final session = VaultSession();
        final shortcuts = FeatureShortcutController();
        addTearDown(() {
          settings.dispose();
          session.dispose();
          shortcuts.dispose();
        });
        final newYearInstant = DateTime.utc(2027, 1, 1, 6, 0); // 11:30 AM IST

        await tester.pumpWidget(
          buildHomeHarness(
            enabled: true,
            nowProvider: () => newYearInstant,
            settings: settings,
            session: session,
            shortcuts: shortcuts,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));

        expect(find.text('Happy New Year 2027!'), findsOneWidget);
        expect(find.text('CampusVault'), findsNothing);
        expect(
          find.byKey(const ValueKey('celebration-particles')),
          findsOneWidget,
        );

        // Header button taps pass straight through while particles play.
        await tester.tap(find.byTooltip('Rearrange'));
        await tester.pump();
        expect(find.byTooltip('Done'), findsOneWidget);

        // Particles stay active past 4.5s.
        await tester.pump(const Duration(milliseconds: 4100));
        expect(
          find.byKey(const ValueKey('celebration-particles')),
          findsOneWidget,
        );

        // Particles stop after 5s while event name remains in the header.
        await tester.pump(const Duration(milliseconds: 600));
        expect(
          find.byKey(const ValueKey('celebration-particles')),
          findsNothing,
        );
        expect(find.text('Happy New Year 2027!'), findsOneWidget);
      },
    );

    testWidgets(
      'replays on every app open from background but ignores transient inactive',
      (tester) async {
        final republicDayInstant = DateTime.utc(2027, 1, 26, 4, 0); // 9:30 AM IST

        await tester.pumpWidget(
          MaterialApp(
            home: CelebrationOverlay(
              enabled: true,
              nowProvider: () => republicDayInstant,
              child: Builder(
                builder: (context) => Scaffold(
                  body: Text(
                    CelebrationScope.todayEventOf(context)?.title ??
                        'CampusVault',
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 5200));
        expect(find.text('Happy Republic Day!'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('celebration-particles')),
          findsNothing,
        );

        // Transient inactive -> resumed (e.g. notification shade) does not replay.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(const ValueKey('celebration-particles')),
          findsNothing,
        );

        // Full background -> resume replays the wish on the same IST day.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.byKey(const ValueKey('celebration-particles')),
          findsOneWidget,
        );

        await tester.pump(const Duration(milliseconds: 5200));
      },
    );

    testWidgets('restores CampusVault title and hides particles when toggled off', (
      tester,
    ) async {
      final holiInstant = DateTime.utc(2027, 3, 22, 4, 0);

      Widget buildApp(bool enabled) => MaterialApp(
        home: CelebrationOverlay(
          enabled: enabled,
          nowProvider: () => holiInstant,
          child: Builder(
            builder: (context) => Scaffold(
              body: Text(
                CelebrationScope.todayEventOf(context)?.title ?? 'CampusVault',
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(buildApp(true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Happy Holi!'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('celebration-particles')),
        findsOneWidget,
      );

      await tester.pumpWidget(buildApp(false));
      await tester.pump();
      expect(find.text('Happy Holi!'), findsNothing);
      expect(find.text('CampusVault'), findsOneWidget);
      expect(find.byKey(const ValueKey('celebration-particles')), findsNothing);
    });

    testWidgets('triggers automatically when crossing midnight IST while open', (
      tester,
    ) async {
      var now = DateTime.utc(2026, 12, 31, 18, 29, 58); // 23:59:58 IST

      await tester.pumpWidget(
        MaterialApp(
          home: CelebrationOverlay(
            enabled: true,
            nowProvider: () => now,
            child: Builder(
              builder: (context) => Scaffold(
                body: Text(
                  CelebrationScope.todayEventOf(context)?.title ??
                      'CampusVault',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('CampusVault'), findsOneWidget);
      expect(find.text('Happy New Year 2027!'), findsNothing);

      // Advance past midnight IST.
      now = DateTime.utc(2026, 12, 31, 18, 30, 1); // 00:00:01 IST
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Happy New Year 2027!'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('celebration-particles')),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 5200));
    });

    testWidgets('respects reduced motion by omitting animated particles', (
      tester,
    ) async {
      final diwaliInstant = DateTime.utc(2027, 10, 29, 12, 0);

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: CelebrationOverlay(
              enabled: true,
              nowProvider: () => diwaliInstant,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Text(
                CelebrationScope.todayEventOf(context)?.title ?? 'CampusVault',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Happy Diwali!'), findsOneWidget);
      expect(find.byKey(const ValueKey('celebration-particles')), findsNothing);
      await tester.pump(const Duration(milliseconds: 5200));
    });
  });

  group('SettingsProvider.festiveWishes', () {
    test('defaults to true and persists toggle updates', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsProvider(prefs);
      addTearDown(settings.dispose);

      expect(settings.festiveWishes, isTrue);

      settings.festiveWishes = false;
      expect(settings.festiveWishes, isFalse);
      expect(prefs.getBool('settings.festiveWishes'), isFalse);
    });
  });
}
