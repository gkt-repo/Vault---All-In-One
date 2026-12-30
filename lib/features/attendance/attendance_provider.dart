import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/db/dao.dart';
import 'attendance_badge.dart';
import 'attendance_models.dart';

typedef DayMarkResult = ({AttEntry added, List<AttEntry> replaced});

class AttendanceProvider extends ChangeNotifier {
  AttendanceProvider({
    Dao<AttSubject>? subjectDao,
    Dao<AttEntry>? entryDao,
  })  : _subjectDao = subjectDao ??
            Dao<AttSubject>(
              'att_subject',
              toMap: (s) => s.toMap(),
              fromMap: AttSubject.fromMap,
            ),
        _entryDao = entryDao ??
            Dao<AttEntry>(
              'att_entry',
              toMap: (e) => e.toMap(),
              fromMap: AttEntry.fromMap,
            );

  final Dao<AttSubject> _subjectDao;
  final Dao<AttEntry> _entryDao;
  Future<void> _mutationLock = Future.value();
  bool _disposed = false;

  List<AttSubject> subjects = [];
  List<AttEntry> entries = [];
  bool loading = true;

  Map<String, AttendanceStats>? _statsCache;
  AttendanceStats? _overallStatsCache;
  Map<String, List<AttEntry>>? _entriesBySubjectCache;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> _load() async {
    subjects = await _subjectDao.all(orderBy: 'name COLLATE NOCASE');
    entries = await _entryDao.all(orderBy: 'createdAt');
    _statsCache = null;
    _overallStatsCache = null;
    _entriesBySubjectCache = null;
    loading = false;
    if (!_disposed) notifyListeners();
  }

  Future<void> load() => _serialized(_load);

  void _buildCache() {
    if (_statsCache != null) return;
    _overallStatsCache = AttendanceStats.of(entries);
    _entriesBySubjectCache = {};
    for (final e in entries) {
      (_entriesBySubjectCache![e.subjectId] ??= []).add(e);
    }
    _statsCache = {};
    for (final s in subjects) {
      _statsCache![s.id] = AttendanceStats.of(_entriesBySubjectCache![s.id] ?? []);
    }
  }

  AttSubject? subjectById(String id) =>
      subjects.where((s) => s.id == id).firstOrNull;

  /// Returns subjects scheduled for [weekday] (1=Monday … 7=Sunday).
  /// Subjects with no days set appear on every day.
  List<AttSubject> subjectsForDay(int weekday) =>
      subjects.where((s) => s.isScheduledOn(weekday)).toList();

  List<AttEntry> entriesFor(String subjectId) {
    _buildCache();
    return _entriesBySubjectCache![subjectId] ?? [];
  }

  List<AttEntry> entriesOn(String subjectId, int dateKey) =>
      entriesFor(subjectId).where((e) => e.dateKey == dateKey).toList();

  /// Returns the shared status for [dateKey] when all entries match, or null
  /// when unmarked or containing mixed statuses.
  AttendanceStatus? uniformStatusOn(String subjectId, int dateKey) {
    final dayEntries = entriesOn(subjectId, dateKey);
    if (dayEntries.isEmpty) return null;
    final first = dayEntries.first.status;
    return dayEntries.every((e) => e.status == first) ? first : null;
  }

  AttendanceStats statsFor(String subjectId) {
    _buildCache();
    return _statsCache![subjectId] ?? AttendanceStats.of([]);
  }

  AttendanceStats get overallStats {
    _buildCache();
    return _overallStatsCache!;
  }

  Future<void> addSubject(AttSubject s) => _serialized(() async {
        await _subjectDao.upsert(s);
        await _load();
      });

  /// Adds OCR suggestions while preserving existing subjects (case-insensitive).
  /// Returns how many subjects were actually created.
  Future<int> addSubjectsFromTimetable(List<String> names) =>
      _serialized(() async {
        final existing =
            subjects.map((s) => s.name.trim().toLowerCase()).toSet();
        var added = 0;
        const colors = [
          0xFF0288D1, 0xFF2E7D32, 0xFFEF6C00, 0xFFC2185B, 0xFF6A1B9A, 0xFF00838F,
        ];
        for (final raw in names) {
          final name = raw.trim();
          if (name.isEmpty || !existing.add(name.toLowerCase())) continue;
          await _subjectDao.upsert(AttSubject(
            name: name,
            color: colors[(subjects.length + added) % colors.length],
          ));
          added++;
        }
        if (added > 0) await _load();
        return added;
      });

  Future<void> updateSubject(AttSubject s) => _serialized(() async {
        await _subjectDao.upsert(s);
        await _load();
      });

  Future<List<AttEntry>> deleteSubject(AttSubject s) => _serialized(() async {
        final removedEntries = List<AttEntry>.from(entriesFor(s.id));
        await _subjectDao.delete(s.id);
        await _entryDao.deleteWhere('subjectId = ?', [s.id]);
        await _load();
        AttendanceTileStats.instance.reload();
        return removedEntries;
      });

  /// Restores a deleted subject along with its captured attendance entries.
  Future<void> restoreSubject(
    AttSubject subject,
    List<AttEntry> removedEntries,
  ) =>
      _serialized(() async {
        await _subjectDao.upsert(subject);
        for (final entry in removedEntries) {
          await _entryDao.upsert(entry);
        }
        await _load();
        AttendanceTileStats.instance.reload();
      });

  Future<AttEntry> addEntry(
    String subjectId,
    int dateKey,
    AttendanceStatus status,
  ) =>
      _serialized(() async {
        final entry =
            AttEntry(subjectId: subjectId, dateKey: dateKey, status: status);
        await _entryDao.upsert(entry);
        await _load();
        AttendanceTileStats.instance.reload();
        return entry;
      });

  Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _mutationLock = _mutationLock.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  /// Marks a single attendance status for [subjectId] on [dateKey] from outside
  /// the calendar.
  ///
  /// Ignores the tap (returning null) if the subject no longer exists or if all
  /// existing entries on [dateKey] already match [status]. Otherwise replaces
  /// that day's entries with a single [status] entry so accidental double-taps
  /// cannot stack duplicates.
  Future<DayMarkResult?> setSingleEntryForDay(
    String subjectId,
    int dateKey,
    AttendanceStatus status,
  ) =>
      _serialized(() async {
        if (subjectById(subjectId) == null) return null;
        final existing = List<AttEntry>.from(entriesOn(subjectId, dateKey));
        if (existing.isNotEmpty && existing.every((e) => e.status == status)) {
          return null;
        }
        final entry =
            AttEntry(subjectId: subjectId, dateKey: dateKey, status: status);
        await _entryDao.deleteWhere(
          'subjectId = ? AND dateKey = ?',
          [subjectId, dateKey],
        );
        try {
          await _entryDao.upsert(entry);
        } catch (_) {
          // Best-effort rollback so a failed upsert does not wipe the day.
          for (final prev in existing) {
            try {
              await _entryDao.upsert(prev);
            } catch (_) {}
          }
          rethrow;
        }
        await _load();
        AttendanceTileStats.instance.reload();
        return (added: entry, replaced: existing);
      });

  /// Undoes a [setSingleEntryForDay] mutation by removing [added] and
  /// restoring every entry in [replaced] whose subject still exists.
  Future<void> restoreDayEntries(AttEntry added, List<AttEntry> replaced) =>
      _serialized(() async {
        final toRestore =
            replaced.where((e) => subjectById(e.subjectId) != null).toList();
        final hasAddedSubject = subjectById(added.subjectId) != null;
        if (!hasAddedSubject && toRestore.isEmpty) return;
        if (hasAddedSubject) {
          await _entryDao.delete(added.id);
        }
        for (final entry in toRestore) {
          await _entryDao.upsert(entry);
        }
        await _load();
        AttendanceTileStats.instance.reload();
      });

  Future<void> deleteEntry(AttEntry e) => _serialized(() async {
        await _entryDao.delete(e.id);
        await _load();
        AttendanceTileStats.instance.reload();
      });
}
