import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:campus_vault/core/db/dao.dart';
import 'package:campus_vault/core/settings/settings_provider.dart';
import 'package:campus_vault/features/attendance/attendance_models.dart';
import 'package:campus_vault/features/attendance/attendance_provider.dart';
import 'package:campus_vault/features/attendance/attendance_screen.dart';

class _InMemoryDao<T> extends Dao<T> {
  _InMemoryDao(
    super.table, {
    required super.toMap,
    required super.fromMap,
    List<T>? initial,
  }) : items = List<T>.from(initial ?? const []);

  final List<T> items;

  @override
  Future<List<T>> all({
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
  }) async =>
      List<T>.from(items);

  @override
  Future<void> upsert(T value) async {
    final map = toMap(value);
    final id = map['id'];
    items.removeWhere((item) => toMap(item)['id'] == id);
    items.add(value);
  }

  @override
  Future<void> delete(String id) async {
    items.removeWhere((item) => toMap(item)['id'] == id);
  }

  @override
  Future<void> deleteWhere(String where, List<Object?> args) async {
    if (where == 'subjectId = ?') {
      items.removeWhere((item) => toMap(item)['subjectId'] == args[0]);
    } else if (where == 'subjectId = ? AND dateKey = ?') {
      items.removeWhere(
        (item) =>
            toMap(item)['subjectId'] == args[0] &&
            toMap(item)['dateKey'] == args[1],
      );
    }
  }
}

Future<({AttendanceProvider provider, SettingsProvider settings})>
    _makeProviders({int subjectCount = 7, bool markToday = true}) async {
  SharedPreferences.setMockInitialValues({'attendance_reminder': false});
  final prefs = await SharedPreferences.getInstance();
  final settings = SettingsProvider(prefs);

  final today = DateTime.now();
  final todayKey = dateKeyOf(today);
  final prevKey = dateKeyOf(today.subtract(const Duration(days: 1)));

  final subjects = List.generate(
    subjectCount,
    (i) => AttSubject(
      id: 's$i',
      name: 'Subject ${i + 1}',
      color: 0xFF0288D1,
      scheduledDays: const [1, 2, 3, 4, 5, 6, 7],
    ),
  );

  final entries = <AttEntry>[
    for (var i = 0; i < subjectCount; i++) ...[
      AttEntry(
        id: 'e_prev_$i',
        subjectId: 's$i',
        dateKey: prevKey,
        status: AttendanceStatus.present,
      ),
      if (markToday)
        AttEntry(
          id: 'e_today_$i',
          subjectId: 's$i',
          dateKey: todayKey,
          status: i.isEven ? AttendanceStatus.present : AttendanceStatus.absent,
        ),
    ],
  ];

  final provider = AttendanceProvider(
    subjectDao: _InMemoryDao<AttSubject>(
      'att_subject',
      toMap: (s) => s.toMap(),
      fromMap: AttSubject.fromMap,
      initial: subjects,
    ),
    entryDao: _InMemoryDao<AttEntry>(
      'att_entry',
      toMap: (e) => e.toMap(),
      fromMap: AttEntry.fromMap,
      initial: entries,
    ),
  );
  await provider.load();
  return (provider: provider, settings: settings);
}

Future<void> _pumpScreen(
  WidgetTester tester, {
  required AttendanceProvider provider,
  required SettingsProvider settings,
  required Size size,
  EdgeInsets padding = EdgeInsets.zero,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ChangeNotifierProvider<SettingsProvider>.value(
      value: settings,
      child: MaterialApp(
        theme: ThemeData.light(useMaterial3: true),
        home: MediaQuery(
          data: MediaQueryData(size: size, padding: padding),
          child: AttendanceScreen(provider: provider),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Today tab uses rounded CircleAvatar cards with quick-mark pills and no 3-dot menu',
    (tester) async {
      final (:provider, :settings) = await _makeProviders(subjectCount: 7);
      addTearDown(provider.dispose);
      addTearDown(settings.dispose);

      await _pumpScreen(
        tester,
        provider: provider,
        settings: settings,
        size: const Size(390, 844),
        padding: const EdgeInsets.only(top: 47, bottom: 34),
      );

      // No 3-dot PopupMenuButton on Today tab.
      expect(find.byType(PopupMenuButton<String>), findsNothing);

      // + Add FAB is pitch black with white icon and label.
      final fab = tester.widget<FloatingActionButton>(
        find.byType(FloatingActionButton),
      );
      expect(fab.backgroundColor, Colors.black);
      expect(fab.foregroundColor, Colors.white);
      final addIcon = tester.widget<Icon>(find.byIcon(Icons.add));
      expect(addIcon.color, Colors.white);
      final addLabel = tester.widget<Text>(find.text('Add'));
      expect(addLabel.style?.color, Colors.white);

      // Cards are rounded with CircleAvatar initials and inline quick-mark pills.
      expect(find.byType(CircleAvatar), findsWidgets);
      expect(find.text('Present'), findsWidgets);
      expect(find.text('Absent'), findsWidgets);
      expect(find.text('Cancelled'), findsWidgets);

      final firstCard = find.byKey(const ValueKey('s0'));
      final rect = tester.getRect(firstCard);
      expect(rect.left, 16);
      expect(rect.right, 374);
      final container = tester.widget<AnimatedContainer>(firstCard);
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.borderRadius, BorderRadius.circular(20));
      expect(decoration.border, isNotNull);
    },
  );

  testWidgets(
    'Today tab uses 12dp gap and fits 7 marked CircleAvatar cards without scrolling on 412x915',
    (tester) async {
      final (:provider, :settings) = await _makeProviders(subjectCount: 7);
      addTearDown(provider.dispose);
      addTearDown(settings.dispose);

      await _pumpScreen(
        tester,
        provider: provider,
        settings: settings,
        size: const Size(412, 915),
        padding: const EdgeInsets.only(top: 48, bottom: 24),
      );
      final listView = find.byType(ListView);
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: listView, matching: find.byType(Scrollable)),
      );
      expect(scrollable.position.maxScrollExtent, 0.0);

      final first = tester.getRect(find.byKey(const ValueKey('s0')));
      final second = tester.getRect(find.byKey(const ValueKey('s1')));
      final tabBarBottom = tester.getRect(find.byType(TabBar)).bottom;
      expect(first.top - tabBarBottom, 14.0);
      expect(second.top - first.bottom, 12.0);
      final progressBottom = tester
          .getRect(
            find.descendant(
              of: find.byKey(const ValueKey('s0')),
              matching: find.byType(LinearProgressIndicator),
            ),
          )
          .bottom;
      final buttonsTop = tester
          .getRect(
            find.descendant(
              of: find.byKey(const ValueKey('s0')),
              matching: find.byType(Wrap),
            ),
          )
          .top;
      expect(buttonsTop - progressBottom, 10.0);
    },
  );

  testWidgets(
    'Today quick-mark pill updates status without showing Undo snackbar',
    (tester) async {
      final (:provider, :settings) =
          await _makeProviders(subjectCount: 1, markToday: false);
      addTearDown(provider.dispose);
      addTearDown(settings.dispose);

      await _pumpScreen(
        tester,
        provider: provider,
        settings: settings,
        size: const Size(390, 844),
      );

      await tester.tap(find.text('Present'));
      await tester.pumpAndSettle();

      expect(
        provider.uniformStatusOn('s0', dateKeyOf(DateTime.now())),
        AttendanceStatus.present,
      );
      expect(find.byType(SnackBar), findsNothing);
      expect(find.text('Undo'), findsNothing);

      await tester.tap(find.text('Absent'));
      await tester.pumpAndSettle();

      expect(
        provider.uniformStatusOn('s0', dateKeyOf(DateTime.now())),
        AttendanceStatus.absent,
      );
      expect(find.byType(SnackBar), findsNothing);
      expect(find.text('Undo'), findsNothing);
    },
  );

  testWidgets(
    'Deleting a subject from All Subjects shows Undo snackbar and restores subject with entries',
    (tester) async {
      final (:provider, :settings) = await _makeProviders(subjectCount: 2);
      addTearDown(provider.dispose);
      addTearDown(settings.dispose);

      await _pumpScreen(
        tester,
        provider: provider,
        settings: settings,
        size: const Size(390, 844),
      );

      await tester.tap(find.text('All Subjects'));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(provider.subjectById('s0'), isNull);
      expect(provider.entriesFor('s0'), isEmpty);
      expect(find.text('Deleted "Subject 1"'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(provider.subjectById('s0')?.name, 'Subject 1');
      expect(provider.entriesFor('s0'), hasLength(2));
    },
  );

  testWidgets(
    'Undo snackbar auto-dismisses after 5 seconds',
    (tester) async {
      final (:provider, :settings) = await _makeProviders(subjectCount: 2);
      addTearDown(provider.dispose);
      addTearDown(settings.dispose);

      await _pumpScreen(
        tester,
        provider: provider,
        settings: settings,
        size: const Size(390, 844),
      );

      await tester.tap(find.text('All Subjects'));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
      expect(find.byType(SnackBar), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets(
    'All Subjects tab uses v3.0.0 CircleAvatar cards, overall card, and 3-dot Edit/Delete menu',
    (tester) async {
      final (:provider, :settings) = await _makeProviders(subjectCount: 3);
      addTearDown(provider.dispose);
      addTearDown(settings.dispose);

      await _pumpScreen(
        tester,
        provider: provider,
        settings: settings,
        size: const Size(390, 844),
      );

      await tester.tap(find.text('All Subjects'));
      await tester.pumpAndSettle();

      expect(find.text('Overall attendance'), findsOneWidget);
      expect(find.byType(CircleAvatar), findsNWidgets(3));
      expect(find.byType(PopupMenuButton<String>), findsNWidgets(3));
      // Right-side marked-today status tick/cross icons are removed; card tint highlights status instead.
      expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
      expect(find.byIcon(Icons.cancel_rounded), findsNothing);
      expect(find.byIcon(Icons.remove_circle_rounded), findsNothing);

      final presentContainer =
          tester.widget<AnimatedContainer>(find.byKey(const ValueKey('s0')));
      final absentContainer =
          tester.widget<AnimatedContainer>(find.byKey(const ValueKey('s1')));
      final presentDeco = presentContainer.decoration as BoxDecoration;
      final absentDeco = absentContainer.decoration as BoxDecoration;
      expect(presentDeco.color, isNot(equals(absentDeco.color)));
      expect(presentDeco.borderRadius, BorderRadius.circular(24));
      expect(presentDeco.border, isNotNull);

      final cardFinder = find.byKey(const ValueKey('s0'));
      final rect = tester.getRect(cardFinder);
      expect(rect.left, 16);
      expect(rect.right, 374);

      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
    },
  );

  testWidgets(
    'Today tab shows multiple entries count in subtitle',
    (tester) async {
      final (:provider, :settings) = await _makeProviders(subjectCount: 1);
      addTearDown(provider.dispose);
      addTearDown(settings.dispose);
      await provider.addEntry(
        's0',
        dateKeyOf(DateTime.now()),
        AttendanceStatus.extra,
      );

      await _pumpScreen(
        tester,
        provider: provider,
        settings: settings,
        size: const Size(390, 844),
      );

      expect(find.textContaining('2 today'), findsOneWidget);
    },
  );
}
