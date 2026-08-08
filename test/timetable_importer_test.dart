import 'package:flutter_test/flutter_test.dart';

import 'package:campus_vault/features/attendance/timetable_importer.dart';

void main() {
  test('returns unique subject suggestions and ignores timetable labels', () {
    final subjects = TimetableImporter.subjectSuggestions('''
      Monday | 09:00 AM | Mathematics
      Tue | 10:00 | Physics Lab
      Wed | 11:00 | Mathematics
      Time | Room | Lunch
    ''');

    expect(subjects, ['Mathematics', 'Physics Lab']);
  });
}
