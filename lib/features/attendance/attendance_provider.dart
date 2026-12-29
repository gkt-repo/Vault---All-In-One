import 'package:flutter/foundation.dart';

import '../../core/db/dao.dart';
import 'attendance_badge.dart';
import 'attendance_models.dart';

class AttendanceProvider extends ChangeNotifier {
  final _subjectDao = Dao<AttSubject>(
    'att_subject',
    toMap: (s) => s.toMap(),
    fromMap: AttSubject.fromMap,
  );
  final _entryDao = Dao<AttEntry>(
    'att_entry',
    toMap: (e) => e.toMap(),
    fromMap: AttEntry.fromMap,
  );

  List<AttSubject> subjects = [];
  List<AttEntry> entries = [];
  bool loading = true;

  Map<String, AttendanceStats>? _statsCache;
  AttendanceStats? _overallStatsCache;
  Map<String, List<AttEntry>>? _entriesBySubjectCache;

  Future<void> load() async {
    subjects = await _subjectDao.all(orderBy: 'name COLLATE NOCASE');
    entries = await _entryDao.all(orderBy: 'createdAt');
    _statsCache = null;
    _overallStatsCache = null;
    _entriesBySubjectCache = null;
    loading = false;
    notifyListeners();
  }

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

  AttendanceStats statsFor(String subjectId) {
    _buildCache();
    return _statsCache![subjectId] ?? AttendanceStats.of([]);
  }

  AttendanceStats get overallStats {
    _buildCache();
    return _overallStatsCache!;
  }

  Future<void> addSubject(AttSubject s) async {
    await _subjectDao.upsert(s);
    await load();
  }

  /// Adds OCR suggestions while preserving existing subjects (case-insensitive).
  /// Returns how many subjects were actually created.
  Future<int> addSubjectsFromTimetable(List<String> names) async {
    final existing = subjects.map((s) => s.name.trim().toLowerCase()).toSet();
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
    if (added > 0) await load();
    return added;
  }

  Future<void> updateSubject(AttSubject s) async {
    await _subjectDao.upsert(s);
    await load();
  }

  Future<void> deleteSubject(AttSubject s) async {
    await _subjectDao.delete(s.id);
    await _entryDao.deleteWhere('subjectId = ?', [s.id]);
    await load();
    AttendanceTileStats.instance.reload();
  }

  Future<AttEntry> addEntry(
      String subjectId, int dateKey, AttendanceStatus status) async {
    final entry =
        AttEntry(subjectId: subjectId, dateKey: dateKey, status: status);
    await _entryDao.upsert(entry);
    await load();
    AttendanceTileStats.instance.reload();
    return entry;
  }

  Future<void> deleteEntry(AttEntry e) async {
    await _entryDao.delete(e.id);
    await load();
    AttendanceTileStats.instance.reload();
  }
}
