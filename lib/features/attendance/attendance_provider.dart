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

  Future<void> load() async {
    subjects = await _subjectDao.all(orderBy: 'name COLLATE NOCASE');
    entries = await _entryDao.all(orderBy: 'createdAt');
    loading = false;
    notifyListeners();
  }

  AttSubject? subjectById(String id) =>
      subjects.where((s) => s.id == id).firstOrNull;

  List<AttEntry> entriesFor(String subjectId) =>
      entries.where((e) => e.subjectId == subjectId).toList();

  List<AttEntry> entriesOn(String subjectId, int dateKey) => entries
      .where((e) => e.subjectId == subjectId && e.dateKey == dateKey)
      .toList();

  AttendanceStats statsFor(String subjectId) =>
      AttendanceStats.of(entriesFor(subjectId));

  AttendanceStats get overallStats => AttendanceStats.of(entries);

  Future<void> addSubject(AttSubject s) async {
    await _subjectDao.upsert(s);
    await load();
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

  Future<void> addEntry(
      String subjectId, int dateKey, AttendanceStatus status) async {
    await _entryDao
        .upsert(AttEntry(subjectId: subjectId, dateKey: dateKey, status: status));
    await load();
    AttendanceTileStats.instance.reload();
  }

  Future<void> deleteEntry(AttEntry e) async {
    await _entryDao.delete(e.id);
    await load();
    AttendanceTileStats.instance.reload();
  }
}
