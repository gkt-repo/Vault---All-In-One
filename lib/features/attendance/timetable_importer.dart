/// Subject-name suggestions extracted from an OCR timetable scan.
///
/// Timetables vary wildly, so this intentionally returns suggestions for the
/// user to confirm instead of silently changing their attendance subjects.
class TimetableImporter {
  static const _weekdays = {
    'mon',
    'monday',
    'tue',
    'tues',
    'tuesday',
    'wed',
    'wednesday',
    'thu',
    'thur',
    'thurs',
    'thursday',
    'fri',
    'friday',
    'sat',
    'saturday',
    'sun',
    'sunday',
  };
  static const _headings = {
    'time',
    'day',
    'days',
    'period',
    'periods',
    'room',
    'venue',
    'class',
    'classes',
    'timetable',
    'schedule',
    'semester',
    'section',
    'faculty',
    'teacher',
    'lunch',
    'break',
    'recess',
    'lab',
    'tutorial',
    'theory',
  };

  static List<String> subjectSuggestions(String recognizedText) {
    final seen = <String>{};
    final result = <String>[];
    for (final line in recognizedText.split(RegExp(r'[\n|]'))) {
      for (final part in line.split(RegExp(r'[,;•]'))) {
        final candidate = _clean(part);
        if (candidate == null) continue;
        final key = candidate.toLowerCase();
        if (seen.add(key)) result.add(candidate);
      }
    }
    return result;
  }

  static String? _clean(String input) {
    var value = input.replaceAll(RegExp(r'\s+'), ' ').trim();
    // OCR often puts a time and subject in one cell.
    value = value
        .replaceAll(
          RegExp(
            r'\b(?:mon|monday|tue|tues|tuesday|wed|wednesday|thu|thur|thurs|thursday|fri|friday|sat|saturday|sun|sunday)\b',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(
          RegExp(r'\b\d{1,2}[:.]\d{2}\s*(?:am|pm)?\b', caseSensitive: false),
          '',
        )
        .replaceAll(
          RegExp(r'\b\d{1,2}\s*(?:am|pm)\b', caseSensitive: false),
          '',
        )
        .replaceAll(
          RegExp(r'\b\d+(?:st|nd|rd|th)?\b', caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'[-–—]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final lower = value.toLowerCase();
    if (value.length < 2 ||
        value.length > 60 ||
        _weekdays.contains(lower) ||
        _headings.contains(lower) ||
        RegExp(r'^\d+$').hasMatch(value)) {
      return null;
    }
    // A timetable cell should look like a compact label, not a sentence.
    if (value.split(' ').length > 7) return null;
    return value;
  }
}
