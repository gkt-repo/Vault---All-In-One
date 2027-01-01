import 'package:flutter/material.dart';

import 'celebration_event.dart';

/// Offline registry of fixed-date Indian national/observance days and
/// precomputed lunar festival dates (2027–2035), anchored to IST (UTC+5:30).
class CelebrationRegistry {
  CelebrationRegistry._();

  static const Duration istOffset = Duration(hours: 5, minutes: 30);

  static const CelebrationEvent _newYear = CelebrationEvent(
    id: 'new_year',
    title: 'Happy New Year!',
    subtitle: 'Wishing you a bright and joyful year ahead',
    style: CelebrationStyle.fireworks,
    palette: [
      Color(0xFFF59E0B),
      Color(0xFFEC4899),
      Color(0xFF2563EB),
      Color(0xFF10B981),
      Color(0xFF8B5CF6),
      Color(0xFFF97316),
      Color(0xFFFACC15),
    ],
    accentColor: Color(0xFFD97706),
    icon: Icons.celebration_rounded,
    priority: 100,
  );

  static const CelebrationEvent _makarSankranti = CelebrationEvent(
    id: 'makar_sankranti',
    title: 'Happy Makar Sankranti & Pongal!',
    subtitle: 'Wishing you warmth, harvest & new beginnings',
    style: CelebrationStyle.sparkles,
    palette: [
      Color(0xFFF59E0B),
      Color(0xFFEA580C),
      Color(0xFF22C55E),
      Color(0xFFFACC15),
    ],
    accentColor: Color(0xFFD97706),
    icon: Icons.wb_sunny_rounded,
    priority: 60,
  );

  static const CelebrationEvent _republicDay = CelebrationEvent(
    id: 'republic_day',
    title: 'Happy Republic Day!',
    subtitle: 'Celebrating the Constitution & spirit of India',
    style: CelebrationStyle.tricolorRibbons,
    palette: [
      Color(0xFFFF9933),
      Color(0xFFFFFFFF),
      Color(0xFF138808),
      Color(0xFF1A4B9C),
    ],
    accentColor: Color(0xFF1A4B9C),
    icon: Icons.flag_rounded,
    priority: 100,
  );

  static const CelebrationEvent _holi = CelebrationEvent(
    id: 'holi',
    title: 'Happy Holi!',
    subtitle: 'May your days be filled with vibrant colors & joy',
    style: CelebrationStyle.confetti,
    palette: [
      Color(0xFFEC4899),
      Color(0xFF06B6D4),
      Color(0xFFFACC15),
      Color(0xFF22C55E),
      Color(0xFFF97316),
      Color(0xFF8B5CF6),
    ],
    accentColor: Color(0xFFDB2777),
    icon: Icons.palette_rounded,
    priority: 90,
  );

  static const CelebrationEvent _independenceDay = CelebrationEvent(
    id: 'independence_day',
    title: 'Happy Independence Day!',
    subtitle: 'Jai Hind — celebrating freedom & unity',
    style: CelebrationStyle.tricolorRibbons,
    palette: [
      Color(0xFFFF9933),
      Color(0xFFFFFFFF),
      Color(0xFF138808),
      Color(0xFF1A4B9C),
    ],
    accentColor: Color(0xFF138808),
    icon: Icons.flag_rounded,
    priority: 100,
  );

  static const CelebrationEvent _rakshaBandhan = CelebrationEvent(
    id: 'raksha_bandhan',
    title: 'Happy Raksha Bandhan!',
    subtitle: 'Celebrating bonds of care, trust & togetherness',
    style: CelebrationStyle.sparkles,
    palette: [
      Color(0xFFF43F5E),
      Color(0xFFF59E0B),
      Color(0xFFFB7185),
      Color(0xFFFDE047),
    ],
    accentColor: Color(0xFFE11D48),
    icon: Icons.favorite_rounded,
    priority: 70,
  );

  static const CelebrationEvent _janmashtami = CelebrationEvent(
    id: 'janmashtami',
    title: 'Happy Janmashtami!',
    subtitle: 'Wishing you peace, wisdom & devotion',
    style: CelebrationStyle.sparkles,
    palette: [
      Color(0xFF0EA5E9),
      Color(0xFF14B8A6),
      Color(0xFFF59E0B),
      Color(0xFF6366F1),
    ],
    accentColor: Color(0xFF0284C7),
    icon: Icons.auto_awesome_rounded,
    priority: 75,
  );

  static const CelebrationEvent _ganeshChaturthi = CelebrationEvent(
    id: 'ganesh_chaturthi',
    title: 'Happy Ganesh Chaturthi!',
    subtitle: 'Ganpati Bappa Morya — wishing wisdom & prosperity',
    style: CelebrationStyle.petals,
    palette: [
      Color(0xFFF97316),
      Color(0xFFEF4444),
      Color(0xFFFACC15),
      Color(0xFFFB923C),
    ],
    accentColor: Color(0xFFEA580C),
    icon: Icons.spa_rounded,
    priority: 80,
  );

  static const CelebrationEvent _teachersDay = CelebrationEvent(
    id: 'teachers_day',
    title: "Happy Teachers' Day!",
    subtitle: 'Grateful to every mentor who lights the way',
    style: CelebrationStyle.sparkles,
    palette: [
      Color(0xFF3B82F6),
      Color(0xFF14B8A6),
      Color(0xFFF59E0B),
      Color(0xFF8B5CF6),
    ],
    accentColor: Color(0xFF2563EB),
    icon: Icons.school_rounded,
    priority: 50,
  );

  static const CelebrationEvent _engineersDay = CelebrationEvent(
    id: 'engineers_day',
    title: "Happy Engineers' Day!",
    subtitle: 'Keep questioning, building & innovating',
    style: CelebrationStyle.confetti,
    palette: [
      Color(0xFF3348B8),
      Color(0xFF0B7A66),
      Color(0xFFF59E0B),
      Color(0xFF38BDF8),
    ],
    accentColor: Color(0xFF3348B8),
    icon: Icons.engineering_rounded,
    priority: 50,
  );

  static const CelebrationEvent _navratri = CelebrationEvent(
    id: 'navratri',
    title: 'Happy Navratri!',
    subtitle: 'Wishing you strength, harmony & festive joy',
    style: CelebrationStyle.petals,
    palette: [
      Color(0xFFE11D48),
      Color(0xFFF97316),
      Color(0xFFFACC15),
      Color(0xFFC026D3),
    ],
    accentColor: Color(0xFFBE123C),
    icon: Icons.local_florist_rounded,
    priority: 75,
  );

  static const CelebrationEvent _gandhiJayanti = CelebrationEvent(
    id: 'gandhi_jayanti',
    title: 'Gandhi Jayanti',
    subtitle: 'Remembering truth, peace & simplicity',
    style: CelebrationStyle.tricolorRibbons,
    palette: [
      Color(0xFFFF9933),
      Color(0xFFFFFFFF),
      Color(0xFF138808),
      Color(0xFF1A4B9C),
    ],
    accentColor: Color(0xFF1A4B9C),
    icon: Icons.volunteer_activism_rounded,
    priority: 85,
  );

  static const CelebrationEvent _dussehra = CelebrationEvent(
    id: 'dussehra',
    title: 'Happy Dussehra!',
    subtitle: 'Celebrating the triumph of good & light',
    style: CelebrationStyle.petals,
    palette: [
      Color(0xFFF97316),
      Color(0xFFFACC15),
      Color(0xFFDC2626),
      Color(0xFFF59E0B),
    ],
    accentColor: Color(0xFFD97706),
    icon: Icons.brightness_7_rounded,
    priority: 85,
  );

  static const CelebrationEvent _diwali = CelebrationEvent(
    id: 'diwali',
    title: 'Happy Diwali!',
    subtitle: 'May light, peace & prosperity fill every home',
    style: CelebrationStyle.fireworks,
    palette: [
      Color(0xFFF59E0B),
      Color(0xFFF97316),
      Color(0xFFEC4899),
      Color(0xFFEF4444),
      Color(0xFF8B5CF6),
      Color(0xFFFACC15),
    ],
    accentColor: Color(0xFFD97706),
    icon: Icons.auto_awesome_rounded,
    priority: 95,
  );

  static const CelebrationEvent _childrensDay = CelebrationEvent(
    id: 'childrens_day',
    title: "Happy Children's Day!",
    subtitle: 'Stay curious, playful & keep dreaming big',
    style: CelebrationStyle.confetti,
    palette: [
      Color(0xFF38BDF8),
      Color(0xFFFB7185),
      Color(0xFFFACC15),
      Color(0xFF4ADE80),
      Color(0xFFA78BFA),
    ],
    accentColor: Color(0xFF0284C7),
    icon: Icons.sentiment_very_satisfied_rounded,
    priority: 55,
  );

  static const CelebrationEvent _christmas = CelebrationEvent(
    id: 'christmas',
    title: 'Merry Christmas!',
    subtitle: 'Warm wishes for peace, kindness & cheer',
    style: CelebrationStyle.sparkles,
    palette: [
      Color(0xFFDC2626),
      Color(0xFF16A34A),
      Color(0xFFFACC15),
      Color(0xFFE2E8F0),
    ],
    accentColor: Color(0xFFDC2626),
    icon: Icons.park_rounded,
    priority: 85,
  );

  /// Fixed Gregorian dates (`month-day`) active every year in IST.
  static const Map<String, List<CelebrationEvent>> _fixedEvents = {
    '01-01': [_newYear],
    '01-26': [_republicDay],
    '08-15': [_independenceDay],
    '09-05': [_teachersDay],
    '09-15': [_engineersDay],
    '10-02': [_gandhiJayanti],
    '11-14': [_childrensDay],
    '12-25': [_christmas],
  };

  /// Solar-transit and lunar festival dates (`YYYY-MM-DD`, IST) for 2027–2035.
  /// Exact observance dates can shift by ±1 day regionally depending on local
  /// sunrise/tithi calculations.
  static const Map<String, List<CelebrationEvent>> _datedEvents = {
    // Makar Sankranti / Pongal (Jan 14–15 based on Uttarayan transit)
    '2027-01-15': [_makarSankranti],
    '2028-01-15': [_makarSankranti],
    '2029-01-14': [_makarSankranti],
    '2030-01-14': [_makarSankranti],
    '2031-01-15': [_makarSankranti],
    '2032-01-15': [_makarSankranti],
    '2033-01-14': [_makarSankranti],
    '2034-01-14': [_makarSankranti],
    '2035-01-15': [_makarSankranti],

    // Holi (Rangwali Holi / Dhulandi)
    '2027-03-22': [_holi],
    '2028-03-11': [_holi],
    '2029-03-01': [_holi],
    '2030-03-20': [_holi],
    '2031-03-09': [_holi],
    '2032-03-27': [_holi],
    '2033-03-16': [_holi],
    '2034-03-05': [_holi],
    '2035-03-24': [_holi],

    // Raksha Bandhan
    '2027-08-17': [_rakshaBandhan],
    '2028-08-05': [_rakshaBandhan],
    '2029-08-23': [_rakshaBandhan],
    '2030-08-13': [_rakshaBandhan],
    '2031-08-02': [_rakshaBandhan],
    '2032-08-20': [_rakshaBandhan],
    '2033-08-10': [_rakshaBandhan],
    '2034-08-29': [_rakshaBandhan],
    '2035-08-18': [_rakshaBandhan],

    // Krishna Janmashtami
    '2027-08-25': [_janmashtami],
    '2028-08-13': [_janmashtami],
    '2029-09-01': [_janmashtami],
    '2030-08-21': [_janmashtami],
    '2031-08-10': [_janmashtami],
    '2032-08-28': [_janmashtami],
    '2033-08-17': [_janmashtami],
    '2034-09-05': [_janmashtami],
    '2035-08-26': [_janmashtami],

    // Ganesh Chaturthi
    '2027-09-04': [_ganeshChaturthi],
    '2028-08-23': [_ganeshChaturthi],
    '2029-09-11': [_ganeshChaturthi],
    '2030-09-01': [_ganeshChaturthi],
    '2031-09-20': [_ganeshChaturthi],
    '2032-09-08': [_ganeshChaturthi],
    '2033-08-28': [_ganeshChaturthi],
    '2034-09-16': [_ganeshChaturthi],
    '2035-09-05': [_ganeshChaturthi],

    // Sharad Navratri (Day 1 / Ghatasthapana)
    '2027-09-30': [_navratri],
    '2028-09-19': [_navratri],
    '2029-10-08': [_navratri],
    '2030-09-28': [_navratri],
    '2031-10-17': [_navratri],
    '2032-10-05': [_navratri],
    '2033-09-24': [_navratri],
    '2034-10-13': [_navratri],
    '2035-10-02': [_navratri],

    // Dussehra (Vijayadashami)
    '2027-10-09': [_dussehra],
    '2028-09-27': [_dussehra],
    '2029-10-16': [_dussehra],
    '2030-10-06': [_dussehra],
    '2031-10-25': [_dussehra],
    '2032-10-14': [_dussehra],
    '2033-10-03': [_dussehra],
    '2034-10-22': [_dussehra],
    '2035-10-11': [_dussehra],

    // Diwali (Lakshmi Puja)
    '2027-10-29': [_diwali],
    '2028-10-17': [_diwali],
    '2029-11-05': [_diwali],
    '2030-10-26': [_diwali],
    '2031-11-14': [_diwali],
    '2032-11-02': [_diwali],
    '2033-10-22': [_diwali],
    '2034-11-10': [_diwali],
    '2035-10-30': [_diwali],
  };

  /// All distinct celebration events in the registry.
  static const List<CelebrationEvent> allEvents = [
    _newYear,
    _makarSankranti,
    _republicDay,
    _holi,
    _independenceDay,
    _rakshaBandhan,
    _janmashtami,
    _ganeshChaturthi,
    _teachersDay,
    _engineersDay,
    _navratri,
    _gandhiJayanti,
    _dussehra,
    _diwali,
    _childrensDay,
    _christmas,
  ];

  /// Converts [instant] into a UTC-flagged [DateTime] whose wall-clock fields
  /// represent Indian Standard Time (UTC+5:30), independent of device timezone.
  static DateTime toIst(DateTime instant) {
    return instant.toUtc().add(istOffset);
  }

  /// Returns `YYYY-MM-DD` for the given IST calendar date.
  static String istDateKey(DateTime instant) {
    final ist = toIst(instant);
    return _formatFullDate(ist.year, ist.month, ist.day);
  }

  /// Duration from [instant] until slightly past the next `00:00:00 IST`.
  static Duration durationUntilNextIstMidnight(DateTime instant) {
    final ist = toIst(instant);
    final nextMidnightIst = DateTime.utc(ist.year, ist.month, ist.day + 1);
    final remaining = nextMidnightIst.difference(ist);
    return remaining + const Duration(milliseconds: 500);
  }

  /// Returns all events matching the given IST calendar date, ordered highest
  /// priority first.
  static List<CelebrationEvent> eventsForIstDate(int year, int month, int day) {
    final monthDay = '${_two(month)}-${_two(day)}';
    final fullDate = _formatFullDate(year, month, day);
    final matches = <CelebrationEvent>[];

    final fixed = _fixedEvents[monthDay];
    if (fixed != null) {
      for (final event in fixed) {
        if (event.id == _newYear.id) {
          matches.add(event.copyWith(title: 'Happy New Year $year!'));
        } else {
          matches.add(event);
        }
      }
    }

    final dated = _datedEvents[fullDate];
    if (dated != null) {
      matches.addAll(dated);
    }

    // Fallback for Makar Sankranti outside the precomputed 2027–2035 window.
    if ((year < 2027 || year > 2035) && month == 1 && day == 14) {
      matches.add(_makarSankranti);
    }

    matches.sort((a, b) => b.priority.compareTo(a.priority));
    return matches;
  }

  /// Resolves the highest-priority celebration active at [now] in IST, or
  /// `null` if today has no active event.
  static CelebrationEvent? activeEvent([DateTime? now]) {
    final ist = toIst(now ?? DateTime.now());
    final matches = eventsForIstDate(ist.year, ist.month, ist.day);
    for (final event in matches) {
      if (event.isActiveAtIst(ist)) {
        return event;
      }
    }
    return null;
  }

  static String _formatFullDate(int year, int month, int day) {
    return '$year-${_two(month)}-${_two(day)}';
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
}
