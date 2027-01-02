import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:campus_vault/core/db/dao.dart';
import 'package:campus_vault/features/attendance/attendance_models.dart';
import 'package:campus_vault/features/attendance/attendance_provider.dart';

AttEntry _entry(AttendanceStatus status) =>
    AttEntry(subjectId: 's1', dateKey: 20260714, status: status);

class _TestDao<T> extends Dao<T> {
  _TestDao(
    super.table,
    this.db, {
    required super.toMap,
    required super.fromMap,
  });

  final Database db;
  bool failNextUpsert = false;

  @override
  Future<List<T>> all({
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
  }) async {
    final rows = await db.query(
      table,
      where: where,
      whereArgs: whereArgs,
      orderBy: orderBy,
    );
    return rows.map(fromMap).toList();
  }

  @override
  Future<void> upsert(T value) async {
    if (failNextUpsert) {
      failNextUpsert = false;
      throw StateError('Simulated upsert failure');
    }
    await db.insert(
      table,
      toMap(value),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> delete(String id) async {
    await db.delete(table, where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<void> deleteWhere(String where, List<Object?> args) async {
    await db.delete(table, where: where, whereArgs: args);
  }
}

void main() {
  group('AttendanceStats', () {
    test('percent is null until a countable class is marked', () {
      expect(const AttendanceStats().percent, isNull);
      // Cancelled classes alone still yield no percentage.
      expect(
        AttendanceStats.of([_entry(AttendanceStatus.cancelled)]).percent,
        isNull,
      );
    });

    test('present and extra count as attended; cancelled is excluded', () {
      final stats = AttendanceStats.of([
        _entry(AttendanceStatus.present),
        _entry(AttendanceStatus.present),
        _entry(AttendanceStatus.extra),
        _entry(AttendanceStatus.absent),
        _entry(AttendanceStatus.cancelled),
        _entry(AttendanceStatus.cancelled),
      ]);
      expect(stats.attended, 3); // 2 present + 1 extra
      expect(stats.held, 4); // attended + 1 absent; cancelled ignored
      expect(stats.percent, closeTo(75.0, 0.0001));
      expect(stats.cancelled, 2);
    });

    test('all absent gives 0%, all attended gives 100%', () {
      expect(
        AttendanceStats.of([_entry(AttendanceStatus.absent)]).percent,
        0,
      );
      expect(
        AttendanceStats.of([
          _entry(AttendanceStatus.present),
          _entry(AttendanceStatus.extra),
        ]).percent,
        100,
      );
    });

    test('uses backup green, orange, red, blue, grey color palette', () {
      expect(AttendanceStats.percentColor(80), const Color(0xFF2E7D32));
      expect(AttendanceStats.percentColor(80, isDark: true), const Color(0xFF66BB6A));
      expect(AttendanceStats.percentColor(65), const Color(0xFFEF6C00));
      expect(AttendanceStats.percentColor(65, isDark: true), const Color(0xFFFFA726));
      expect(AttendanceStats.percentColor(50), const Color(0xFFC62828));
      expect(AttendanceStats.percentColor(50, isDark: true), const Color(0xFFEF5350));
      expect(AttendanceStatus.present.colorFor(false), const Color(0xFF2E7D32));
      expect(AttendanceStatus.present.colorFor(true), const Color(0xFF66BB6A));
      expect(AttendanceStatus.absent.colorFor(false), const Color(0xFFC62828));
      expect(AttendanceStatus.absent.colorFor(true), const Color(0xFFEF5350));
      expect(AttendanceStatus.cancelled.colorFor(false), const Color(0xFF757575));
      expect(AttendanceStatus.cancelled.colorFor(true), const Color(0xFFBDBDBD));
      expect(AttendanceStatus.extra.colorFor(false), const Color(0xFF1565C0));
      expect(AttendanceStatus.extra.colorFor(true), const Color(0xFF64B5F6));
    });
  });

  group('date keys', () {
    test('round-trip through yyyyMMdd', () {
      final d = DateTime(2026, 7, 14);
      expect(dateKeyOf(d), 20260714);
      expect(dateFromKey(20260714), d);
      // Single-digit month/day pad correctly.
      expect(dateKeyOf(DateTime(2026, 1, 5)), 20260105);
      expect(dateFromKey(20260105), DateTime(2026, 1, 5));
    });

    test('status db round-trip', () {
      for (final s in AttendanceStatus.values) {
        expect(AttendanceStatus.fromDb(s.dbValue), s);
      }
    });
  });

  group('AttendanceProvider single-mark outside calendar', () {
    late Database db;
    late _TestDao<AttEntry> entryDao;
    late AttendanceProvider provider;
    const today = 20261229;
    const yesterday = 20261228;

    setUpAll(sqfliteFfiInit);

    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      await db.execute('''
        CREATE TABLE att_subject(
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          color INTEGER,
          scheduledDays TEXT NOT NULL DEFAULT '',
          createdAt INTEGER NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE att_entry(
          id TEXT PRIMARY KEY,
          subjectId TEXT NOT NULL,
          dateKey INTEGER NOT NULL,
          status TEXT NOT NULL,
          createdAt INTEGER NOT NULL
        )
      ''');
      entryDao = _TestDao<AttEntry>(
        'att_entry',
        db,
        toMap: (e) => e.toMap(),
        fromMap: AttEntry.fromMap,
      );
      provider = AttendanceProvider(
        subjectDao: _TestDao<AttSubject>(
          'att_subject',
          db,
          toMap: (s) => s.toMap(),
          fromMap: AttSubject.fromMap,
        ),
        entryDao: entryDao,
      );
      await provider.addSubject(AttSubject(id: 's1', name: 'Maths'));
      await provider.addSubject(AttSubject(id: 's2', name: 'Physics'));
    });

    tearDown(() => db.close());

    test('ignores duplicate same-status mark and replaces on different status',
        () async {
      final first =
          await provider.setSingleEntryForDay('s1', today, AttendanceStatus.present);
      expect(first, isNotNull);
      expect(first!.replaced, isEmpty);
      expect(provider.entriesOn('s1', today).map((e) => e.status),
          [AttendanceStatus.present]);
      expect(provider.uniformStatusOn('s1', today), AttendanceStatus.present);

      // Same status again is ignored.
      final dup =
          await provider.setSingleEntryForDay('s1', today, AttendanceStatus.present);
      expect(dup, isNull);
      expect(provider.entriesOn('s1', today), hasLength(1));

      // Different status replaces today's entry.
      final changed =
          await provider.setSingleEntryForDay('s1', today, AttendanceStatus.absent);
      expect(changed, isNotNull);
      expect(changed!.replaced.map((e) => e.id), [first.added.id]);
      expect(provider.entriesOn('s1', today).map((e) => e.status),
          [AttendanceStatus.absent]);
      expect(provider.uniformStatusOn('s1', today), AttendanceStatus.absent);

      // Undo restores the original entry cleanly.
      await provider.restoreDayEntries(changed.added, changed.replaced);
      final restored = provider.entriesOn('s1', today);
      expect(restored.map((e) => e.id), [first.added.id]);
      expect(restored.map((e) => e.status), [AttendanceStatus.present]);
    });

    test('Undo of an initial mark removes it', () async {
      final first =
          await provider.setSingleEntryForDay('s1', today, AttendanceStatus.cancelled);
      expect(first, isNotNull);
      await provider.restoreDayEntries(first!.added, first.replaced);
      expect(provider.entriesOn('s1', today), isEmpty);
      expect(provider.uniformStatusOn('s1', today), isNull);
    });

    test('is scoped to one subject and one day', () async {
      await provider.addEntry('s1', yesterday, AttendanceStatus.present);
      await provider.setSingleEntryForDay('s1', today, AttendanceStatus.present);
      await provider.setSingleEntryForDay('s2', today, AttendanceStatus.absent);
      await provider.setSingleEntryForDay('s1', today, AttendanceStatus.cancelled);

      expect(provider.entriesOn('s1', yesterday).map((e) => e.status),
          [AttendanceStatus.present]);
      expect(provider.entriesOn('s1', today).map((e) => e.status),
          [AttendanceStatus.cancelled]);
      expect(provider.entriesOn('s2', today).map((e) => e.status),
          [AttendanceStatus.absent]);
    });

    test('calendar addEntry still allows multiple entries per day', () async {
      final e1 = await provider.addEntry('s1', today, AttendanceStatus.present);
      final e2 = await provider.addEntry('s1', today, AttendanceStatus.present);
      expect(provider.entriesOn('s1', today), hasLength(2));
      expect(provider.uniformStatusOn('s1', today), AttendanceStatus.present);

      // Tapping same status from outside preserves existing calendar entries.
      final ignored =
          await provider.setSingleEntryForDay('s1', today, AttendanceStatus.present);
      expect(ignored, isNull);
      expect(provider.entriesOn('s1', today).map((e) => e.id), [e1.id, e2.id]);

      // Tapping different status replaces both and Undo restores both.
      final replaced =
          await provider.setSingleEntryForDay('s1', today, AttendanceStatus.absent);
      expect(replaced, isNotNull);
      expect(replaced!.replaced.map((e) => e.id), [e1.id, e2.id]);
      expect(provider.entriesOn('s1', today).map((e) => e.status),
          [AttendanceStatus.absent]);

      await provider.restoreDayEntries(replaced.added, replaced.replaced);
      expect(provider.entriesOn('s1', today).map((e) => e.id), [e1.id, e2.id]);
    });

    test('uniformStatusOn is null for mixed entries and switching replaces all',
        () async {
      final e1 = await provider.addEntry('s1', today, AttendanceStatus.present);
      final e2 = await provider.addEntry('s1', today, AttendanceStatus.extra);
      expect(provider.uniformStatusOn('s1', today), isNull);

      final replaced =
          await provider.setSingleEntryForDay('s1', today, AttendanceStatus.absent);
      expect(replaced, isNotNull);
      expect(replaced!.replaced.map((e) => e.id), [e1.id, e2.id]);
      expect(provider.entriesOn('s1', today).map((e) => e.status),
          [AttendanceStatus.absent]);

      await provider.restoreDayEntries(replaced.added, replaced.replaced);
      expect(provider.entriesOn('s1', today).map((e) => e.id), [e1.id, e2.id]);
    });

    test('serializes rapid double-taps without creating duplicates', () async {
      final results = await Future.wait([
        provider.setSingleEntryForDay('s1', today, AttendanceStatus.present),
        provider.setSingleEntryForDay('s1', today, AttendanceStatus.present),
      ]);
      expect(results.whereType<DayMarkResult>(), hasLength(1));
      expect(provider.entriesOn('s1', today).map((e) => e.status),
          [AttendanceStatus.present]);

      final flip = await Future.wait([
        provider.setSingleEntryForDay('s1', today, AttendanceStatus.absent),
        provider.setSingleEntryForDay('s1', today, AttendanceStatus.cancelled),
      ]);
      expect(flip.whereType<DayMarkResult>(), hasLength(2));
      expect(provider.entriesOn('s1', today).map((e) => e.status),
          [AttendanceStatus.cancelled]);
    });

    test('Undo and marking after deleting a subject leave no orphan entries',
        () async {
      final first =
          await provider.setSingleEntryForDay('s1', today, AttendanceStatus.present);
      final switched =
          await provider.setSingleEntryForDay('s1', today, AttendanceStatus.absent);
      expect(first, isNotNull);
      expect(switched, isNotNull);

      final s1 = provider.subjectById('s1')!;
      await provider.deleteSubject(s1);

      await provider.restoreDayEntries(switched!.added, switched.replaced);
      final afterDelete =
          await provider.setSingleEntryForDay('s1', today, AttendanceStatus.present);
      expect(afterDelete, isNull);
      expect(provider.entries, isEmpty);
      expect(provider.overallStats.held, 0);
      expect(await db.query('att_entry'), isEmpty);
    });

    test('failed upsert rolls back existing day entries without deadlocking',
        () async {
      final first =
          await provider.setSingleEntryForDay('s1', today, AttendanceStatus.present);
      expect(first, isNotNull);

      entryDao.failNextUpsert = true;
      await expectLater(
        provider.setSingleEntryForDay('s1', today, AttendanceStatus.absent),
        throwsStateError,
      );

      await provider.load();
      expect(provider.entriesOn('s1', today).map((e) => e.id), [first!.added.id]);
      expect(provider.entriesOn('s1', today).map((e) => e.status),
          [AttendanceStatus.present]);

      // Subsequent mutations still run cleanly after an error.
      final next =
          await provider.setSingleEntryForDay('s1', today, AttendanceStatus.cancelled);
      expect(next, isNotNull);
      expect(provider.entriesOn('s1', today).map((e) => e.status),
          [AttendanceStatus.cancelled]);
    });

    test('Undo after provider disposal updates DB without throwing', () async {
      final local = AttendanceProvider(
        subjectDao: _TestDao<AttSubject>(
          'att_subject',
          db,
          toMap: (s) => s.toMap(),
          fromMap: AttSubject.fromMap,
        ),
        entryDao: entryDao,
      );
      await local.load();
      final marked =
          await local.setSingleEntryForDay('s1', today, AttendanceStatus.present);
      expect(marked, isNotNull);
      local.dispose();

      await local.restoreDayEntries(marked!.added, marked.replaced);
      expect(await db.query('att_entry'), isEmpty);
    });

    test('concurrent deleteSubject and mark never leave orphan rows', () async {
      final s1 = provider.subjectById('s1')!;
      await Future.wait([
        provider.deleteSubject(s1),
        provider.setSingleEntryForDay('s1', today, AttendanceStatus.present),
      ]);
      expect(await db.query('att_entry'), isEmpty);
      expect(provider.entries, isEmpty);
    });

    test('deleteSubject returns entries and restoreSubject recovers subject and history',
        () async {
      await provider.addEntry('s1', yesterday, AttendanceStatus.present);
      await provider.addEntry('s1', today, AttendanceStatus.absent);
      final s1 = provider.subjectById('s1')!;

      final removed = await provider.deleteSubject(s1);
      expect(removed, hasLength(2));
      expect(provider.subjectById('s1'), isNull);
      expect(await db.query('att_entry'), isEmpty);

      await provider.restoreSubject(s1, removed);
      expect(provider.subjectById('s1')?.name, 'Maths');
      expect(provider.entriesFor('s1'), hasLength(2));
      expect(provider.statsFor('s1').percent, closeTo(50.0, 0.0001));
    });
  });
}
